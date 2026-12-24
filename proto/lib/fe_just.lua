-- SPDX-License-Identifier: MIT
-- just frontend: a justfile -> Lua text for lib/rt/just.lua (spec/12-just.md). Originally written by
-- Jan Kotek for Appubox (a just 1.59 subset).
-- Pure compiler: just's lexer, parser and analyzer. units() emits the parsed items as one Lua table literal and a call
-- __j.main(items); the runtime adds imported files, analyzes (fe.analyze) and runs. A lexing or parsing error is
-- emitted as __j.fail(error) so the runtime prints it in just's form, with its source context.
-- Output, errors and exit codes follow just 1.59 for the supported subset; everything else fails with "unsupported:".
local fe = {program = true, chunk = true, environment = "just"}
local VERSION = "1.59.0"

-- errors are tables {k = "just", msg, tok, code}; tok = {line, col, len} (0-based), src and path when known. What to
-- write instead of an unsupported thing is said when it is printed (lib/rt/just.lua, lib/rt/hints/just.lua)
local function jerr(t) t.k = "just" error(t, 0) end
local function unsupported(what, tok) jerr { msg = "unsupported: " .. what, tok = tok, code = 1 } end
fe.jerr, fe.unsupported, fe.VERSION = jerr, unsupported, VERSION

local function blt(a, b)
  local n = math.min(#a, #b)
  for i = 1, n do
    local x, y = a:byte(i), b:byte(i)
    if x ~= y then return x < y end
  end
  return #a < #b
end

-- display width as unicode-width 0.2's str width (what just uses to align --list): control characters 1, "\r\n" 1,
local function count(n, noun) return n .. " " .. noun .. (n == 1 and "" or "s") end
local function list_or(t, conj)
  if #t <= 1 then return t[1] or "" end
  if #t == 2 then return t[1] .. " " .. conj .. " " .. t[2] end
  return table.concat(t, ", ", 1, #t - 1) .. ", " .. conj .. " " .. t[#t]
end

-- ---------------------------------------------------------------------------------------------- lexer (lexer.rs)
local KIND_NAMES = {
  AmpersandAmpersand = "'&&'", Asterisk = "'*'", At = "'@'", Backtick = "backtick", Bang = "'!'", BangEquals = "'!='",
  BangTilde = "'!~'", BarBar = "'||'", BraceL = "'{'", BraceR = "'}'", BracketL = "'['", BracketR = "']'",
  ByteOrderMark = "byte order mark", Colon = "':'", ColonColon = "'::'", ColonEquals = "':='", Comma = "','",
  Comment = "comment", Dedent = "dedent", Dollar = "'$'", Eof = "end of file", Eol = "end of line", Equals = "'='",
  EqualsEquals = "'=='", EqualsTilde = "'=~'", Identifier = "identifier", Indent = "indent",
  InterpolationEnd = "'}}'", InterpolationStart = "'{{'", ParenL = "'('", ParenR = "')'", Plus = "'+'",
  PlusPlus = "'++'", QuestionMark = "?", Slash = "'/'", StringToken = "string", Text = "command text",
  Whitespace = "whitespace",
}
local KIND_ORDER = {}
for i, k in ipairs { "AmpersandAmpersand", "Asterisk", "At", "Backtick", "Bang", "BangEquals", "BangTilde", "BarBar",
  "BraceL", "BraceR", "BracketL", "BracketR", "ByteOrderMark", "Colon", "ColonColon", "ColonEquals", "Comma", "Comment",
  "Dedent", "Dollar", "Eof", "Eol", "Equals", "EqualsEquals", "EqualsTilde", "FormatStringContinue", "FormatStringEnd",
  "FormatStringStart", "Identifier", "Indent", "InterpolationEnd", "InterpolationStart", "ParenL", "ParenR", "Plus",
  "PlusPlus", "QuestionMark", "Slash", "StringToken", "Text", "Unspecified", "Whitespace" } do KIND_ORDER[k] = i end

local function showws(s) return (s:gsub("\t", "␉"):gsub(" ", "␠")) end

local SINGLE = { ["$"] = "Dollar", ["*"] = "Asterisk", [","] = "Comma", ["/"] = "Slash", ["?"] = "QuestionMark", ["@"] = "At" }
local OPEN = { ["("] = "Paren", ["["] = "Bracket", ["{"] = "Brace" }
local CLOSE = { [")"] = "Paren", ["]"] = "Bracket", ["}"] = "Brace" }
local DKIND = { ["("] = "ParenL", [")"] = "ParenR", ["["] = "BracketL", ["]"] = "BracketR", ["{"] = "BraceL", ["}"] = "BraceR" }
local DCHARS = { Paren = { "(", ")" }, Bracket = { "[", "]" }, Brace = { "{", "}" } }

local function lex(src, path)
  local n = #src
  local nlines = 0
  do
    local i = 1
    while i <= n do
      local j = src:find("\n", i, true); nlines = nlines + 1
      if not j then break end
      i = j + 1
    end
  end
  local toks, ind, istack, delims = {}, { "" }, {}, {}
  local body, pending = false, false
  local soff, sline, scol, eoff, eline, ecol = 0, 0, 0, 0, 0, 0

  local function nextc() return src:sub(eoff + 1, eoff + 1) end
  local function rest_starts(s) return src:sub(eoff + 1, eoff + #s) == s end
  local function at_eof() return eoff >= n end
  local function at_eol() return nextc() == "\n" or rest_starts("\r\n") end
  local function advance()
    local c = nextc()
    eoff = eoff + 1; ecol = ecol + 1
    if c == "\n" and eline + 1 < nlines then ecol = 0; eline = eline + 1 end
  end
  local function lexeme() return src:sub(soff + 1, eoff) end
  local function token(kind)
    toks[#toks + 1] = { kind = kind, off = soff, len = eoff - soff, line = sline, col = scol, s = src:sub(soff + 1, eoff), src = src, path = path }
    soff, sline, scol = eoff, eline, ecol
  end
  local function cerr(msg, len)
    jerr { msg = msg, tok = { line = sline, col = scol, len = len or (eoff - soff), src = src, path = path }, code = 1 }
  end
  local function cur() return ind[#ind] end
  local function indented() return cur() ~= "" end
  local function dedent() token("Dedent"); ind[#ind] = nil; pending = false; body = false end
  local function ws_token() while nextc() == " " or nextc() == "\t" do advance() end token("Whitespace") end
  local function starts(s, p) return s:sub(1, #p) == p end

  -- (the next byte that is no white space, kept: a run of blank lines asks for the same one at each)
  local solid = 0
  local function nextsolid()
    if solid <= eoff then solid = src:find("[^ \t\r\n]", eoff + 1) or n + 1 end
    return solid
  end

  local function line_start()
    local nb = src:find("[^ \t]", eoff + 1) or n + 1
    local ws, r2 = src:sub(eoff + 1, nb - 1), src:sub(nb, nb + 1)
    if #delims > 0 or #istack > 0 then
      if ws ~= "" then ws_token() end
      return
    end
    local c = cur()
    local bws = ws:sub(1, math.min(#c, #ws))
    local spaces, tabs = ws:find(" ", 1, true) ~= nil, ws:find("\t", 1, true) ~= nil
    local bspaces, btabs = bws:find(" ", 1, true) ~= nil, bws:find("\t", 1, true) ~= nil
    local in_stack = false
    for _, x in ipairs(ind) do if x == ws then in_stack = true end end
    local kind, mws
    if r2:sub(1, 1) == "\n" or r2 == "\r\n" or r2 == "" then kind = "blank"
    elseif ws == c then kind = "continue"
    elseif in_stack then kind = "decrease"
    elseif body and starts(ws, c) then kind = "continue"
    elseif body and bspaces and btabs then kind = "mixed"; mws = bws
    elseif not body and spaces and tabs then kind = "mixed"; mws = ws
    elseif #ws < #c then kind = "inconsistent"
    elseif body and #bws >= #c and not starts(bws, c) then kind = "inconsistent"
    elseif #ws >= #c and not starts(ws, c) then kind = "inconsistent"
    else kind = "increase" end
    if kind == "blank" then
      -- (the next line with text starts at the margin: the indented lines end here)
      local text = nextsolid()
      if text <= n and text > eoff + 1 and src:sub(text - 1, text - 1) == "\n" then while indented() do dedent() end end
      if ws ~= "" then ws_token() end
    elseif kind == "continue" then
      if c ~= "" then for _ = 1, #c do advance() end token("Whitespace") end
    elseif kind == "decrease" then
      while cur() ~= ws do dedent() end
      if ws ~= "" then ws_token() end
    elseif kind == "mixed" then
      for _ = 1, #mws do advance() end
      cerr("found a mix of tabs and spaces in leading whitespace: `" .. showws(mws) ..
        "`\nleading whitespace may consist of tabs or spaces, but not both")
    elseif kind == "inconsistent" then
      for _ = 1, #ws do advance() end
      cerr("recipe line has inconsistent leading whitespace, started with `" .. showws(c) ..
        "` but found line with `" .. showws(ws) .. "`")
    else
      while nextc() == " " or nextc() == "\t" do advance() end
      ind[#ind + 1] = lexeme(); token("Indent")
      if pending then body = true end
    end
  end

  local function lex_string()
    if rest_starts("'''") or rest_starts('"""') or rest_starts("```") then
      cerr("unsupported: indented strings and backticks (''' \"\"\" ```)", 3)
    end
    local d = nextc()
    local last = toks[#toks]
    if d ~= "`" and last and last.kind == "Identifier" and last.s == "f" then
      cerr("unsupported: format strings (f\"...\")", 1)
    end
    advance()
    local esc = false
    while true do
      if at_eof() then cerr(d == "`" and "unterminated backtick" or "unterminated string", 1) end
      local ch = nextc()
      if not esc and d == '"' and ch == "\\" then esc = true
      elseif esc and d == '"' and ch == "u" then esc = false
      elseif not esc and ch == d then break
      else esc = false end
      advance()
    end
    advance()
    token(d == "`" and "Backtick" or "StringToken")
  end

  local function lex_normal(c)
    if c == " " or c == "\t" then ws_token()
    elseif c == "!" then
      advance()
      if nextc() == "=" then advance(); token("BangEquals") elseif nextc() == "~" then advance(); token("BangTilde") else token("Bang") end
    elseif c == "#" then
      advance(); while not (at_eol() or at_eof()) do advance() end token("Comment")
    elseif SINGLE[c] then advance(); token(SINGLE[c])
    elseif c == "&" or c == "|" then
      advance()
      if nextc() == c then advance(); token(c == "&" and "AmpersandAmpersand" or "BarBar")
      else
        token("Unspecified")
        if at_eof() then cerr("expected character `" .. c .. "` but found end-of-file") end
        advance(); cerr("expected character `" .. c .. "`")
      end
    elseif OPEN[c] then delims[#delims + 1] = { OPEN[c], sline }; advance(); token(DKIND[c])
    elseif CLOSE[c] then
      local top = table.remove(delims)
      if not top then cerr("unexpected closing delimiter `" .. c .. "`") end
      if top[1] ~= CLOSE[c] then
        cerr("mismatched closing delimiter `" .. c .. "`, did you mean to close the `" .. DCHARS[top[1]][1] .. "` on line " .. (top[2] + 1) .. "?")
      end
      advance(); token(DKIND[c])
    elseif c == "+" then advance(); if nextc() == "+" then advance(); token("PlusPlus") else token("Plus") end
    elseif c == ":" then
      advance()
      if nextc() == "=" then advance(); token("ColonEquals")
      elseif nextc() == ":" then advance(); token("ColonColon")
      else token("Colon"); pending = true end
    elseif c == "=" then
      advance()
      if nextc() == "=" then advance(); token("EqualsEquals") elseif nextc() == "~" then advance(); token("EqualsTilde") else token("Equals") end
    elseif c == "\\" then
      advance()
      if nextc() == "\n" then advance(); ws_token()
      elseif nextc() == "\r" then
        advance(); if nextc() ~= "\n" then cerr("unpaired carriage return") end
        advance(); ws_token()
      elseif not at_eof() then cerr("`\\" .. nextc() .. "` is not a valid escape sequence")
      else cerr("expected escape sequence but found end-of-file") end
    elseif c == "\n" or c == "\r" then
      if c == "\r" then advance(); if nextc() ~= "\n" then cerr("unpaired carriage return") end end
      advance()
      token((#delims > 0 or #istack > 0) and "Whitespace" or "Eol")
    elseif rest_starts("\239\187\191") then for _ = 1, 3 do advance() end token("ByteOrderMark")
    elseif c == "`" or c == '"' or c == "'" then lex_string()
    elseif c:match("[%a_]") then
      advance(); while nextc():match("^[%w_-]$") do advance() end token("Identifier")
    else
      local b = c:byte()
      local k = b >= 0xf0 and 4 or b >= 0xe0 and 3 or b >= 0xc0 and 2 or 1
      local ch = src:sub(eoff + 1, eoff + k)
      for _ = 1, k do if not at_eof() then advance() end end
      local m = "unknown start of token '" .. ch .. "'"
      if not (b > 0x20 and b < 0x7f) then
        local okc, cp = pcall(utf8.codepoint, ch, 1, 1, true)
        m = m .. (" (U+%04X)"):format(okc and cp or b)
      end
      cerr(m)
    end
  end

  local function lex_body()
    local term
    while true do
      if rest_starts("{{{{") then for _ = 1, 4 do advance() end
      elseif rest_starts("\n") then term = "nl"; break
      elseif rest_starts("\r\n") then term = "crnl"; break
      elseif rest_starts("{{") then term = "interp"; break
      elseif at_eof() then term = "eof"; break
      else advance() end
    end
    if eoff > soff then token("Text") end
    if term == "nl" then advance(); token("Eol")
    elseif term == "crnl" then advance(); advance(); token("Eol")
    elseif term == "interp" then advance(); advance(); token("InterpolationStart"); istack[#istack + 1] = toks[#toks] end
  end

  while true do
    if scol == 0 then line_start() end
    local c = nextc()
    if c == "" then break end
    if #istack > 0 then
      if rest_starts("}}") and #delims == 0 then
        istack[#istack] = nil; advance(); advance(); token("InterpolationEnd")
      else
        lex_normal(c)
      end
    elseif body then lex_body()
    else lex_normal(c) end
  end
  if #istack > 0 then jerr { msg = "unterminated interpolation", tok = istack[#istack], code = 1 } end
  while indented() do dedent() end
  token("Eof")
  return toks
end

-- ---------------------------------------------------------------------------------------------- parser (parser.rs)
local SET_BOOL = {
  ["allow-duplicate-recipes"] = true, ["allow-duplicate-variables"] = true, ["default-list"] = true,
  ["default-script"] = true, ["dotenv-load"] = true, ["dotenv-override"] = true, ["dotenv-required"] = true,
  export = true, fallback = true, guards = true, ["ignore-comments"] = true, lazy = true, lists = true,
  ["no-cd"] = true, ["no-exit-message"] = true, ["positional-arguments"] = true, quiet = true, unstable = true,
  ["windows-powershell"] = true,
}
local SET_VALUE = {
  ["dotenv-command"] = true, ["dotenv-filename"] = true, ["dotenv-path"] = true, indentation = true,
  ["minimum-version"] = true, ["script-interpreter"] = true, shell = true, tempdir = true, ["windows-shell"] = true,
  ["working-directory"] = true,
}
-- settings with an effect this subset implements; every other bool setting is accepted only as `false` (= default)
local SET_SUPPORTED = {
  ["allow-duplicate-recipes"] = true, ["allow-duplicate-variables"] = true, export = true, ["ignore-comments"] = true,
  ["dotenv-load"] = true, ["positional-arguments"] = true, quiet = true, ["windows-powershell"] = true, shell = true, ["windows-shell"] = true,
}
local RECURSION_LIMIT = 256
-- the attribute n of a list of them, or nil
local function has(attrs, n) for _, a in ipairs(attrs or {}) do if a.name == n then return a end end end
-- recipe attributes of this subset: name -> {fewest, most arguments}; ATTRS_UNSUPPORTED: just's others
local ATTRS = {
  confirm = { 0, 1 }, default = { 0, 0 }, doc = { 0, 1 }, ["exit-message"] = { 0, 0 }, group = { 1, 1 }, linux = { 0, 0 },
  macos = { 0, 0 }, ["no-cd"] = { 0, 0 }, ["no-exit-message"] = { 0, 0 }, ["no-quiet"] = { 0, 0 }, openbsd = { 0, 0 },
  ["positional-arguments"] = { 0, 0 }, private = { 0, 0 }, unix = { 0, 0 }, windows = { 0, 0 },
}
local ATTRS_UNSUPPORTED = { arg = true, extension = true, metadata = true, parallel = true, script = true, ["working-directory"] = true }

local function parse(toks)
  local i = 1
  local expected = {}
  local items = {}
  local depth = 0

  local function sig(j)
    j = j or i
    while toks[j].kind == "Whitespace" do j = j + 1 end
    return toks[j], j
  end
  local function nexttok() return (sig()) end
  local function next_are(kinds)
    expected[kinds[1]] = true
    local j = i
    for _, k in ipairs(kinds) do
      local t, jj = sig(j)
      if t.kind ~= k then return false end
      j = jj + 1
      if t.kind == "Eof" and _ < #kinds then return false end
    end
    return true
  end
  local function line_is(kinds)
    expected[kinds[1]] = true
    local j = i
    for _, k in ipairs(kinds) do
      local t, jj = sig(j)
      if t.kind ~= k then return false end
      if t.kind == "Eof" then return false end
      j = jj + 1
    end
    local t = sig(j)
    return t.kind == "Comment" or t.kind == "Eof" or t.kind == "Eol"
  end
  local function next_is(k) return next_are { k } end
  local function next_is_keyword(kw) local t = nexttok(); return t.kind == "Identifier" and t.s == kw end
  local function advance()
    expected = {}
    local t, j = sig()
    i = j + 1
    return t
  end
  local function accept(k) if next_is(k) then return advance() end end
  local function accepted(k) return accept(k) ~= nil end
  local function unexpected()
    local ks = {}
    for k in pairs(expected) do if k ~= "ByteOrderMark" then ks[#ks + 1] = k end end
    table.sort(ks, function(a, b) return KIND_ORDER[a] < KIND_ORDER[b] end)
    for n, k in ipairs(ks) do ks[n] = KIND_NAMES[k] or k end
    local t = nexttok()
    jerr { msg = "expected " .. list_or(ks, "or") .. ", but found " .. (KIND_NAMES[t.kind] or t.kind), tok = t, code = 1 }
  end
  local function expect(k) return accept(k) or unexpected() end
  local function expect_eol()
    accept("Comment")
    if next_is("Eof") then return end
    expect("Eol")
  end
  local function accept_keyword(kw) if next_is_keyword(kw) then return advance() end end
  local function cerr(msg, tok) jerr { msg = msg, tok = tok, code = 1 } end
  local function no_namepath()
    if next_is("ColonColon") then unsupported("modules (`a::b` paths)", nexttok()) end
  end

  local parse_expression, parse_value

  local function cook(tok)
    local s = tok.s
    local d = s:sub(1, 1)
    local raw = s:sub(2, -2)
    if d == "'" then return raw end
    local o, j = {}, 1
    while j <= #raw do
      local c = raw:sub(j, j)
      if c ~= "\\" then o[#o + 1] = c; j = j + 1
      else
        local e = raw:sub(j + 1, j + 1)
        local map = { n = "\n", r = "\r", t = "\t", ["\\"] = "\\", ['"'] = '"', ["\n"] = "" }
        if map[e] then o[#o + 1] = map[e]; j = j + 2
        elseif e == "\r" then
          if raw:sub(j + 2, j + 2) ~= "\n" then cerr("`\\\\r` is not a valid escape sequence", tok) end
          j = j + 3
        elseif e == "u" then
          if raw:sub(j + 2, j + 2) ~= "{" then cerr("expected unicode escape sequence delimiter `{` but found `" .. raw:sub(j + 2, j + 2) .. "`", tok) end
          local close = raw:find("}", j + 3, true)
          local hex = close and raw:sub(j + 3, close - 1) or raw:sub(j + 3)
          if not close then cerr("unterminated unicode escape sequence", tok) end
          if hex == "" then cerr("unicode escape sequences must not be empty", tok) end
          if not hex:match("^%x+$") then cerr("expected hex digit [0-9A-Fa-f] but found `" .. hex:match("[^%x]") .. "`", tok) end
          if #hex > 6 then cerr("unicode escape sequence starting with `\\u{" .. hex:sub(1, 7) .. "` longer than six hex digits", tok) end
          local cp = tonumber(hex, 16)
          if cp > 0x10ffff or (cp >= 0xd800 and cp <= 0xdfff) then cerr("unicode escape sequence value `" .. hex .. "` greater than maximum valid code point `10FFFF`", tok) end
          o[#o + 1] = utf8.char(cp); j = close + 1
        else
          local ce = e
          if e == "`" then ce = "\\`" elseif e == "'" then ce = "'" elseif e:byte() and (e:byte() < 0x20 or e:byte() >= 0x7f) then ce = ("\\u{%x}"):format(e:byte()) end
          cerr("`\\" .. ce .. "` is not a valid escape sequence", tok)
        end
      end
    end
    return table.concat(o)
  end

  local function shell_expanded_next()
    local j = i
    while toks[j].kind == "Whitespace" do j = j + 1 end
    return toks[j].kind == "Identifier" and toks[j].s == "x" and toks[j + 1].kind == "StringToken"
  end

  local function parse_sequence()
    -- the (
    advance()
    local args = {}
    while not next_is("ParenR") do
      args[#args + 1] = parse_expression(false)
      if not accepted("Comma") then break end
    end
    expect("ParenR")
    return args
  end

  function parse_value()
    if next_is("Bang") then unsupported("the `!` operator", nexttok()) end
    if shell_expanded_next() then unsupported("shell-expanded strings (x\"...\")", nexttok()) end
    if next_is("StringToken") then
      local t = advance()
      return { t = "str", tok = t, cooked = cook(t) }
    elseif next_is("Backtick") then
      local t = advance()
      local contents = t.s:sub(2, -2)
      if contents:sub(1, 2) == "#!" then cerr("backticks may not start with `#!`", t) end
      return { t = "bt", tok = t, contents = contents }
    elseif next_is("Identifier") then
      if next_is_keyword("assert") then unsupported("assert()", nexttok()) end
      local name = advance()
      if next_is("ParenL") then
        return { t = "call", name = name.s, tok = name, args = parse_sequence() }
      end
      return { t = "var", name = name.s, tok = name }
    elseif next_is("ParenL") then
      advance()
      local e = parse_expression(false)
      expect("ParenR")
      return { t = "group", e = e }
    elseif next_is("BracketL") then
      unsupported("list literals ([...])", nexttok())
    end
    unexpected()
  end

  local parse_conjunct
  local function parse_conditional()
    -- the if
    advance()
    local first = nexttok()
    local c = parse_expression(true)
    if c.t ~= "cmp" then unsupported("non-comparison `if` conditions", first) end
    expect("BraceL")
    local th = parse_expression(false)
    expect("BraceR")
    local el
    if accept_keyword("else") then
      if next_is_keyword("if") then el = parse_conditional()
      else
        expect("BraceL"); el = parse_expression(false); expect("BraceR")
      end
    else
      unsupported("`if` without `else`", first)
    end
    return { t = "if", lhs = c.lhs, op = c.op, rhs = c.rhs, th = th, el = el }
  end

  function parse_conjunct()
    if next_is_keyword("if") then return parse_conditional() end
    local slash = accept("Slash")
    if slash then return { t = "join", r = parse_conjunct(), tok = slash } end
    local v = parse_value()
    local op = accept("Slash")
    if op then return { t = "join", l = v, r = parse_conjunct(), tok = op } end
    if next_is("PlusPlus") then unsupported("the `++` operator", nexttok()) end
    op = accept("Plus")
    if op then return { t = "cat", l = v, r = parse_conjunct(), tok = op } end
    return v
  end

  local function parse_comparison(cond)
    local lhs = parse_conjunct()
    local t = nexttok()
    local op
    if next_is("BangEquals") then op = "!="
    elseif next_is("EqualsTilde") or next_is("BangTilde") then unsupported("regular expression conditions (`=~`, `!~`)", t)
    elseif next_is("EqualsEquals") then op = "==" end
    if not op then return lhs end
    if not cond then unsupported("comparisons outside `if`", t) end
    advance()
    return { t = "cmp", lhs = lhs, op = op, rhs = parse_conjunct(), tok = t }
  end

  function parse_expression(cond)
    if depth >= RECURSION_LIMIT then cerr("parsing recursion depth exceeded", nexttok()) end
    depth = depth + 1
    local e = parse_comparison(cond)
    if next_is("AmpersandAmpersand") then unsupported("the `&&` operator in expressions", nexttok()) end
    if next_is("BarBar") then unsupported("the `||` operator", nexttok()) end
    depth = depth - 1
    return e
  end

  local function take_doc()
    local n = #items
    if n < 2 or items[n].t ~= "nl" or items[n - 1].t ~= "comment" then return nil end
    local first
    if n == 2 then first = true elseif items[n - 2].t == "nl" then first = false else return nil end
    local contents = items[n - 1].s
    if first and contents:sub(1, 2) == "#!" then return nil end
    local doc = contents:sub(2):match("^%s*(.-)%s*$")
    if doc == "" then return nil end
    items[n] = nil; items[n - 1] = nil
    return doc
  end

  local function parse_param(kind)
    local export = accepted("Dollar")
    local name = expect("Identifier")
    local default
    if accepted("Equals") then default = parse_value() end
    return { name = name.s, tok = name, kind = kind, export = export, default = default }
  end

  local function accept_dependency()
    if next_is("Identifier") then
      local name = advance()
      no_namepath()
      return { name = name.s, tok = name, args = {} }
    end
    local star = next_is("Asterisk")
    if star or next_is("ParenL") then
      if star then unsupported("mapped dependencies (*(...))", nexttok()) end
      advance()
      local name = expect("Identifier")
      no_namepath()
      local args = {}
      while not accepted("ParenR") do
        if next_is("Asterisk") then unsupported("starred dependency arguments", nexttok()) end
        args[#args + 1] = parse_expression(false)
      end
      return { name = name.s, tok = name, args = args, paren = true }
    end
  end

  local function parse_body()
    local lines = {}
    if accepted("Indent") then
      while not accepted("Dedent") do
        local number = toks[i].line
        local frags = {}
        if not accepted("Eol") then
          while not (accepted("Eol") or next_is("Dedent")) do
            local t = accept("Text")
            if t then frags[#frags + 1] = { text = t.s, tok = t }
            elseif accepted("InterpolationStart") then
              frags[#frags + 1] = { expr = parse_expression(false) }
              expect("InterpolationEnd")
            else
              unexpected()
            end
          end
        end
        lines[#lines + 1] = { frags = frags, number = number }
      end
    end
    while #lines > 0 and #lines[#lines].frags == 0 do lines[#lines] = nil end
    return lines
  end

  local function parse_recipe(quiet, attrs)
    local name = expect("Identifier")
    local params = {}
    while next_is("Identifier") or next_is("Dollar") do params[#params + 1] = parse_param("") end
    local kind = accepted("Plus") and "+" or accepted("Asterisk") and "*" or ""
    if kind ~= "" then
      params[#params + 1] = parse_param(kind)
      local t = nexttok()
      if t.kind == "Identifier" then cerr("parameter `" .. t.s .. "` follows variadic parameter", t) end
    end
    expect("Colon")
    local deps = {}
    while true do
      local d = accept_dependency()
      if not d then break end
      deps[#deps + 1] = d
    end
    local priors = #deps
    if accepted("AmpersandAmpersand") then
      local k = #deps
      while true do
        local d = accept_dependency()
        if not d then break end
        deps[#deps + 1] = d
      end
      if #deps == k then unexpected() end
    end
    if next_are { "Comment", "Eol", "Indent" } or next_are { "Eol", "Indent" } then expect_eol() end
    local body = parse_body()
    local shebang = body[1] and body[1].frags[1] and body[1].frags[1].text and body[1].frags[1].text:sub(1, 2) == "#!" or false
    local r = {
      t = "recipe", name = name.s, tok = name, params = params, deps = deps, priors = priors, body = body,
      quiet = quiet, shebang = shebang, private = name.s:sub(1, 1) == "_" or has(attrs, "private") ~= nil, doc = take_doc(), line = name.line,
      attrs = attrs or {},
    }
    -- [doc] replaces the comment: --show prints no comment then, --list the attribute's text (adoc)
    local da = has(attrs, "doc")
    if da then r.doc = nil r.adoc = da.args[1] or false end
    return r
  end

  local function parse_set()
    -- the set
    advance()
    local name = expect("Identifier")
    local k = name.s
    if k == "lists" then unsupported("setting `lists`", name) end
    if SET_BOOL[k] then
      local v = true
      if accepted("ColonEquals") then
        local id = expect("Identifier")
        if id.s == "true" then v = true elseif id.s == "false" then v = false
        else cerr("expected keyword `true` or `false` but found identifier `" .. id.s .. "`", id) end
      end
      if v and not SET_SUPPORTED[k] then unsupported("setting `" .. k .. "`", name) end
      return { t = "set", name = k, tok = name, value = v }
    end
    if not SET_VALUE[k] then cerr("unknown setting `" .. k .. "`", name) end
    expect("ColonEquals")
    if not SET_SUPPORTED[k] then unsupported("setting `" .. k .. "`", name) end
    expect("BracketL")
    local cmd = parse_expression(false)
    local args = {}
    if accepted("Comma") then
      while not next_is("BracketR") do
        args[#args + 1] = parse_expression(false)
        if not accepted("Comma") then break end
      end
    end
    expect("BracketR")
    local v = { cmd, table.unpack(args) }
    for n, e in ipairs(v) do
      if e.t ~= "str" then unsupported("non-literal `set " .. k .. "` values", e.tok or name) end
      v[n] = e.cooked
    end
    return { t = "set", name = k, tok = name, value = v }
  end

  -- [name], [name(ARG, ...)], [name: ARG], several in one pair of brackets or on lines of their own; ARG a string literal
  local function parse_attributes()
    local attrs, first, seen = {}, nil, {}
    while next_is("BracketL") do
      local open = advance()
      first = first or open
      repeat
        local name = expect("Identifier")
        local args = {}
        if ATTRS_UNSUPPORTED[name.s] then unsupported("attribute `" .. name.s .. "`", name) end
        if accepted("ParenL") then
          while not next_is("ParenR") do
            local t = nexttok()
            if t.kind ~= "StringToken" then cerr("attribute `" .. name.s .. "` arguments must be string literals", t) end
            advance()
            args[#args + 1] = t
            if not accepted("Comma") then break end
          end
          expect("ParenR")
        elseif accepted("Colon") then
          local t = nexttok()
          if t.kind ~= "StringToken" then cerr("attribute `" .. name.s .. "` arguments must be string literals", t) end
          advance()
          args[1] = t
        end
        local spec = ATTRS[name.s]
        if not spec then
          cerr("unknown attribute `" .. name.s .. "`", name)
        end
        local n, lo, hi = #args, spec[1], spec[2]
        if n < lo or n > hi then
          local m = "attribute `" .. name.s .. "` got " .. count(n, "argument") .. " but takes "
          if lo == hi then m = m .. count(lo, "argument") elseif n > hi then m = m .. "at most " .. count(hi, "argument") else m = m .. "at least " .. count(lo, "argument") end
          cerr(m, name)
        end
        if seen[name.s] and name.s ~= "group" then
          cerr("attribute `" .. name.s .. "` first used on line " .. (seen[name.s].line + 1) .. " is duplicated on line " .. (name.line + 1), name)
        end
        seen[name.s] = seen[name.s] or name
        local texts, cooked = {}, {}
        for k, t in ipairs(args) do texts[k] = t.s; cooked[k] = cook(t) end
        attrs[#attrs + 1] = { name = name.s, tok = name, args = cooked, text = name.s .. (n > 0 and "(" .. table.concat(texts, ", ") .. ")" or "") }
      until not accepted("Comma")
      expect("BracketR")
      expect_eol()
    end
    -- at the end of the file just still wants an item
    if next_is("Eof") then expected = { At = true, BracketL = true, Comment = true, Eol = true, Identifier = true } unexpected() end
    if next_is("Eol") or next_is("Comment") then cerr("extraneous attribute", first) end
    return attrs
  end

  local function parse_item(attrs)
    attrs = attrs or {}
    local function plain(what)
      for _, a in ipairs(attrs) do if a.name ~= "private" then unsupported("attribute `" .. a.name .. "` on " .. what, a.tok) end end
    end
    local c = accept("Comment")
    if c then return { t = "comment", s = c.s:gsub("%s+$", "") } end
    if accepted("Eol") then return { t = "nl" } end
    if next_is("Identifier") then
      local w = nexttok().s
      if w == "alias" and next_are { "Identifier", "Identifier", "ColonEquals" } then
        advance()
        local name = expect("Identifier"); advance()
        for _, a in ipairs(attrs) do if a.name ~= "private" then cerr("alias `" .. name.s .. "` has invalid attribute `" .. a.name .. "`", name) end end
        local target = expect("Identifier")
        no_namepath()
        return { t = "alias", name = name.s, tok = name, target = target.s, ttok = target, line = name.line,
          private = name.s:sub(1, 1) == "_" or has(attrs, "private") ~= nil }
      end
      if w == "eager" and next_are { "Identifier", "Identifier", "ColonEquals" } then unsupported("eager assignments", nexttok()) end
      if w == "export" and next_are { "Identifier", "Identifier", "ColonEquals" } then
        advance()
        local name = expect("Identifier"); advance()
        plain("an assignment")
        return { t = "assign", name = name.s, tok = name, value = parse_expression(false), export = true, private = name.s:sub(1, 1) == "_" or has(attrs, "private") ~= nil }
      end
      if w == "unexport" and line_is { "Identifier", "Identifier" } then unsupported("unexport", nexttok()) end
      if w == "import" and (next_are { "Identifier", "Identifier", "StringToken" } or next_are { "Identifier", "QuestionMark" } or next_are { "Identifier", "StringToken" }) then
        unsupported("import", nexttok())
      end
      if w == "mod" and (line_is { "Identifier", "Identifier" } or next_are { "Identifier", "Identifier", "Identifier", "StringToken" } or
          next_are { "Identifier", "Identifier", "StringToken" } or next_are { "Identifier", "QuestionMark" }) then
        unsupported("mod (modules)", nexttok())
      end
      if w == "set" and (next_are { "Identifier", "Identifier", "ColonEquals" } or line_is { "Identifier", "Identifier" }) then
        if attrs[1] then unsupported("attributes on a setting", attrs[1].tok) end
        return parse_set()
      end
      if next_are { "Identifier", "ParenL" } then unsupported("user-defined functions", nexttok()) end
      if next_are { "Identifier", "ColonEquals" } then
        local name = advance(); advance()
        plain("an assignment")
        return { t = "assign", name = name.s, tok = name, value = parse_expression(false), private = name.s:sub(1, 1) == "_" or has(attrs, "private") ~= nil }
      end
      return parse_recipe(false, attrs)
    end
    if accepted("At") then return parse_recipe(true, attrs) end
    unexpected()
  end

  accept("ByteOrderMark")
  while not accepted("Eof") do
    local attrs = next_is("BracketL") and parse_attributes() or nil
    local item = parse_item(attrs)
    items[#items + 1] = item
    local unterminated
    if item.t == "nl" then unterminated = false
    elseif item.t == "recipe" then
      if #item.body == 0 then unterminated = true else items[#items + 1] = { t = "nl" }; unterminated = false end
    else unterminated = true end
    if unterminated then
      local cm = accept("Comment")
      if cm then items[#items + 1] = { t = "comment", s = cm.s:gsub("%s+$", "") } end
      if not next_is("Eof") then expect("Eol"); items[#items + 1] = { t = "nl" } end
    end
  end
  return items
end

local CONSTANTS = {
  HEX = "0123456789abcdef", HEXLOWER = "0123456789abcdef", HEXUPPER = "0123456789ABCDEF", PATH_SEP = "/",
  PATH_VAR_SEP = ":", CLEAR = "\27c", NORMAL = "\27[0m", BOLD = "\27[1m", ITALIC = "\27[3m", UNDERLINE = "\27[4m",
  INVERT = "\27[7m", HIDE = "\27[8m", STRIKETHROUGH = "\27[9m", BLACK = "\27[30m", RED = "\27[31m",
  GREEN = "\27[32m", YELLOW = "\27[33m", BLUE = "\27[34m", MAGENTA = "\27[35m", CYAN = "\27[36m", WHITE = "\27[37m",
  BG_BLACK = "\27[40m", BG_RED = "\27[41m", BG_GREEN = "\27[42m", BG_YELLOW = "\27[43m", BG_BLUE = "\27[44m",
  BG_MAGENTA = "\27[45m", BG_CYAN = "\27[46m", BG_WHITE = "\27[47m",
}


-- builtin functions of this subset: name -> {min, max (nil = unbounded), nil, arity text as just says it};
-- lib/rt/just.lua has their code
local FUNCTIONS = {
  justfile_directory = { 0, 0, nil, "0" }, justfile = { 0, 0, nil, "0" },
  invocation_directory = { 0, 0, nil, "0" }, invocation_directory_native = { 0, 0, nil, "0" },
  env_var = { 1, 1, nil, "1" }, env_var_or_default = { 2, 2, nil, "2" }, env = { 1, 2, nil, "1 to 2" },
  quote = { 1, 1, nil, "1" }, join = { 2, nil, nil, "2 or more" }, replace = { 3, 3, nil, "3" },
}
for w in ("uppercase lowercase capitalize trim trim_start trim_end file_name parent_directory extension file_stem " ..
  "without_extension clean absolute_path path_exists error sha256 encode_uri_component"):gmatch("%S+") do FUNCTIONS[w] = { 1, 1, nil, "1" } end
for w in ("trim_start_match trim_start_matches trim_end_match trim_end_matches append prepend"):gmatch("%S+") do FUNCTIONS[w] = { 2, 2, nil, "2" } end
for w in ("os os_family arch num_cpus"):gmatch("%S+") do FUNCTIONS[w] = { 0, 0, nil, "0" } end
local JUST_FUNCTIONS = {}
for w in ([[absolute_path append arch blake3 blake3_file bool cache_directory canonicalize capitalize choose clean
  config_directory config_local_directory data_directory data_local_directory datetime datetime_utc
  encode_uri_component env env_var env_var_or_default error executable_directory extension file_name file_stem
  home_directory invocation_directory invocation_directory_native is_dependency join join_list just_executable
  just_pid just_version justfile justfile_directory kebabcase len lowercamelcase lowercase module_directory
  module_file module_path num_cpus num_jobs os os_family parent_directory path_exists prepend quote read
  recipe_name replace replace_regex require runtime_directory semver_matches sha256 sha256_file shell
  shoutykebabcase shoutysnakecase show snakecase source_directory source_file split style titlecase trim trim_end
  trim_end_match trim_end_matches trim_start trim_start_match trim_start_matches uppercamelcase uppercase uuid
  which without_extension]]):gmatch("%S+") do JUST_FUNCTIONS[w] = true end

local function fname(name)
  local p = name:match("^(.*)_dir$")
  if p then return p .. "_directory" end
  p = name:match("^(.*)_dir_native$")
  if p then return p .. "_directory_native" end
  return name
end

local function expr_str(e)
  local t = e.t
  if t == "str" or t == "bt" then return e.tok.s
  elseif t == "var" then return e.name
  elseif t == "call" then
    local a = {}
    for n, x in ipairs(e.args) do a[n] = expr_str(x) end
    return e.name .. "(" .. table.concat(a, ", ") .. ")"
  elseif t == "cat" then return expr_str(e.l) .. " + " .. expr_str(e.r)
  elseif t == "join" then return e.l and (expr_str(e.l) .. " / " .. expr_str(e.r)) or ("/ " .. expr_str(e.r))
  elseif t == "group" then return "(" .. expr_str(e.e) .. ")"
  elseif t == "if" then
    local s = "if " .. expr_str(e.lhs) .. " " .. e.op .. " " .. expr_str(e.rhs) .. " { " .. expr_str(e.th) .. " }"
    if e.el.t == "if" then return s .. " else " .. expr_str(e.el) end
    return s .. " else { " .. expr_str(e.el) .. " }"
  end
  return "?"
end

-- variables referenced by an expression (for resolution and evaluation order)
local function refs(e, f)
  local t = e.t
  if t == "var" then f(e)
  elseif t == "call" then for _, x in ipairs(e.args) do refs(x, f) end
  elseif t == "cat" or t == "join" then if e.l then refs(e.l, f) end refs(e.r, f)
  elseif t == "group" then refs(e.e, f)
  elseif t == "if" then refs(e.lhs, f); refs(e.rhs, f); refs(e.th, f); refs(e.el, f) end
end
local function calls(e, f)
  local t = e.t
  if t == "call" then f(e); for _, x in ipairs(e.args) do calls(x, f) end
  elseif t == "cat" or t == "join" then if e.l then calls(e.l, f) end calls(e.r, f)
  elseif t == "group" then calls(e.e, f)
  elseif t == "if" then calls(e.lhs, f); calls(e.rhs, f); calls(e.th, f); calls(e.el, f) end
end

-- ---------------------------------------------------------------------------------------------- analyzer
-- a recipe for other systems ([windows], [macos] ... without [linux] or [unix]) is not there at all on Linux
local PLATFORMS = { linux = true, macos = true, openbsd = true, unix = true, windows = true }
local function enabled(r)
  local any = false
  for _, a in ipairs(r.attrs or {}) do
    if a.name == "linux" or a.name == "unix" then return true end
    if PLATFORMS[a.name] then any = true end
  end
  return not any
end

local function analyze(items)
  local jf = { assignments = {}, aorder = {}, recipes = {}, rorder = {}, settings = {}, aliases = {}, alorder = {} }
  local sets = {}
  for _, it in ipairs(items) do
    if it.t == "set" then
      if sets[it.name] then
        jerr { msg = "setting `" .. it.name .. "` first set on line " .. (sets[it.name].tok.line + 1) .. " is redefined on line " .. (it.tok.line + 1), tok = it.tok, code = 1 }
      end
      sets[it.name] = it
      jf.settings[it.name] = it.value
    end
  end
  local S = jf.settings
  for _, it in ipairs(items) do
    if it.t == "assign" then
      local prev = jf.assignments[it.name]
      if prev and not S["allow-duplicate-variables"] then
        jerr { msg = "variable `" .. it.name .. "` has multiple definitions", tok = it.tok, code = 1 }
      end
      if not prev then jf.aorder[#jf.aorder + 1] = it.name end
      jf.assignments[it.name] = it
    elseif it.t == "recipe" and enabled(it) then
      -- analyzer.rs analyze_recipe: on every recipe item, also one a later duplicate replaces
      local r = it
      local seen, passed_default = {}, false
      for _, p in ipairs(r.params) do
        if seen[p.name] then
          jerr { msg = "recipe `" .. r.name .. "` has duplicate parameter `" .. p.name .. "`", tok = p.tok, code = 1 }
        end
        seen[p.name] = true
        if p.default then passed_default = true
        elseif passed_default and p.kind ~= "*" then
          jerr { msg = "non-default parameter `" .. p.name .. "` follows default parameter", tok = p.tok, code = 1 }
        end
      end
      local prev = jf.recipes[it.name]
      if prev and not S["allow-duplicate-recipes"] then
        jerr { msg = "recipe `" .. it.name .. "` first defined on line " .. (prev.line + 1) .. " is redefined on line " .. (it.line + 1), tok = it.tok, code = 1 }
      end
      if prev then
        for n, x in ipairs(jf.rorder) do if x == prev then table.remove(jf.rorder, n) break end end
      end
      jf.rorder[#jf.rorder + 1] = it
      jf.recipes[it.name] = it
    end
  end
  jf.default = jf.rorder[1]
  for _, r in ipairs(jf.rorder) do
    if has(r.attrs, "default") then
      if jf.default ~= r and has(jf.default.attrs, "default") then unsupported("more than one [default] recipe", has(r.attrs, "default").tok) end
      jf.default = r
    end
  end
  -- aliases (analyzer.rs): one name each, never a recipe's, and a recipe to stand for
  for _, it in ipairs(items) do
    if it.t == "alias" then
      local prev = jf.aliases[it.name]
      if prev then
        jerr { msg = "alias `" .. it.name .. "` first defined on line " .. (prev.line + 1) .. " is redefined on line " .. (it.line + 1), tok = it.tok, code = 1 }
      end
      jf.aliases[it.name] = it
      jf.alorder[#jf.alorder + 1] = it
    end
  end
  for _, a in ipairs(jf.alorder) do
    local r = jf.recipes[a.name]
    if r then jerr { msg = "alias `" .. a.name .. "` defined on line " .. (a.line + 1) .. " is redefined as a recipe on line " .. (r.line + 1), tok = r.tok, code = 1 } end
    a.recipe = jf.recipes[a.target]
    if not a.recipe then jerr { msg = "alias `" .. a.name .. "` has an unknown target `" .. a.target .. "`", tok = a.tok, code = 1 } end
  end
  for _, r in ipairs(items) do
    if r.t == "recipe" then
      -- linewise recipes: a line (not a continuation) may not start with whitespace beyond the body indentation
      if not r.shebang then
        local continued = false
        for _, l in ipairs(r.body) do
          local f = l.frags[1]
          local comment = not continued and S["ignore-comments"] and f and f.text and f.text:sub(1, 1) == "#"
          if not continued and f and f.text and f.text:match("^[ \t]") then
            jerr { msg = "recipe line has extra leading whitespace", tok = f.tok, code = 1 }
          end
          local last = l.frags[#l.frags]
          continued = not comment and last ~= nil and last.text ~= nil and last.text:sub(-1) == "\\"
        end
      end
    end
  end

  local function check_calls(e)
    calls(e, function(c)
      local f = FUNCTIONS[fname(c.name)]
      if not f then
        if JUST_FUNCTIONS[fname(c.name)] then unsupported("function `" .. c.name .. "`", c.tok) end
        jerr { msg = "call to undefined function `" .. c.name .. "`", tok = c.tok, code = 1 }
      end
      local n = #c.args
      if n < f[1] or (f[2] and n > f[2]) then
        jerr { msg = "function `" .. c.name .. "` called with " .. count(n, "argument") .. " but takes " .. f[4], tok = c.tok, code = 1 }
      end
    end)
  end

  -- assignments: resolution, cycles, evaluation order (alphabetical, dependencies first: variable_resolver.rs)
  local names = {}
  for k in pairs(jf.assignments) do names[#names + 1] = k end
  table.sort(names, blt)
  local done, stack, order = {}, {}, {}
  local function resolve(name)
    if done[name] then return end
    stack[#stack + 1] = name
    local a = jf.assignments[name]
    refs(a.value, function(v)
      if done[v.name] then return end
      for n, s in ipairs(stack) do
        if s == v.name then
          local circle = { table.unpack(stack, n) }
          circle[#circle + 1] = v.name
          local at = jf.assignments[v.name].tok
          if #circle == 2 then
            jerr { msg = "variable `" .. v.name .. "` is defined in terms of itself", tok = at, code = 1 }
          end
          jerr { msg = "variable `" .. v.name .. "` depends on its own value: `" .. table.concat(circle, " -> ") .. "`", tok = at, code = 1 }
        end
      end
      if jf.assignments[v.name] then resolve(v.name)
      elseif not CONSTANTS[v.name] then jerr { msg = "variable `" .. v.name .. "` not defined", tok = v.tok, code = 1 } end
    end)
    done[name] = true
    order[#order + 1] = name
    stack[#stack] = nil
  end
  for _, k in ipairs(names) do resolve(k); check_calls(jf.assignments[k].value) end
  jf.eval_order = order

  -- recipes
  for _, r in ipairs(jf.rorder) do
    local function check(e, scope)
      refs(e, function(v)
        if not (scope[v.name] or jf.assignments[v.name] or CONSTANTS[v.name]) then
          jerr { msg = "variable `" .. v.name .. "` not defined", tok = v.tok, code = 1 }
        end
      end)
      check_calls(e)
    end
    local scope = {}
    for _, p in ipairs(r.params) do
      if p.default then check(p.default, scope) end
      scope[p.name] = true
    end
    for _, d in ipairs(r.deps) do
      local dr = jf.recipes[d.name]
      if not dr then jerr { msg = "recipe `" .. r.name .. "` has unknown dependency `" .. d.name .. "`", tok = d.tok, code = 1 } end
      local min, max, variadic = 0, #dr.params, false
      for _, p in ipairs(dr.params) do
        if not p.default and p.kind ~= "*" then min = min + 1 end
        if p.kind ~= "" then variadic = true end
      end
      local found = #d.args
      if found < min or (not variadic and found > max) then
        local m = "dependency `" .. d.name .. "` got " .. count(found, "argument") .. " but takes "
        if min == max and not variadic then m = m .. count(min, "argument")
        elseif found < min then m = m .. "at least " .. count(min, "argument")
        else m = m .. "at most " .. count(max, "argument") end
        jerr { msg = m, tok = d.tok, code = 1 }
      end
      for _, a in ipairs(d.args) do check(a, scope) end
    end
    -- with `set ignore-comments`, names in a linewise recipe's comment lines are not resolved (unresolved_recipe.rs)
    local continued = false
    for _, l in ipairs(r.body) do
      local f1 = l.frags[1]
      local comment = not r.shebang and not continued and S["ignore-comments"] and f1 and f1.text and f1.text:sub(1, 1) == "#"
      if not comment then
        for _, f in ipairs(l.frags) do if f.expr then check(f.expr, scope) end end
      end
      local last = l.frags[#l.frags]
      continued = not comment and last ~= nil and last.text ~= nil and last.text:sub(-1) == "\\"
    end
  end
  -- circular recipe dependencies
  local state = {}
  local path = {}
  local function visit(r)
    if state[r.name] == 2 then return end
    path[#path + 1] = r.name
    state[r.name] = 1
    for _, d in ipairs(r.deps) do
      if state[d.name] == 1 then
        local start
        for n, x in ipairs(path) do if x == d.name then start = n end end
        local circle = { table.unpack(path, start) }
        circle[#circle + 1] = d.name
        if #circle == 2 then jerr { msg = "recipe `" .. r.name .. "` depends on itself", tok = d.tok, code = 1 } end
        jerr { msg = "recipe `" .. r.name .. "` has circular dependency `" .. table.concat(circle, " -> ") .. "`", tok = d.tok, code = 1 }
      end
      visit(jf.recipes[d.name])
    end
    state[r.name] = 2
    path[#path] = nil
  end
  for _, r in ipairs(jf.rorder) do visit(r) end
  return jf
end


fe.blt, fe.count, fe.list_or, fe.CONSTANTS, fe.FUNCTIONS, fe.fname = blt, count, list_or, CONSTANTS, FUNCTIONS, fname
fe.expr_str, fe.refs, fe.calls = expr_str, refs, calls
fe.lex, fe.parse, fe.analyze, fe.has = lex, parse, analyze, has

-- the items as a Lua table literal. Tokens keep only what messages need; their source and file name are the runtime's
local function lit(s) return (string.format("%q", s):gsub("\\\n", "\\n"):gsub("\r", "\\r")) end
local function serialize(v)
  local hoist, n = {}, 0
  local function ser(x, depth)
    local t = type(x)
    if t == "string" then return lit(x) end
    if t ~= "table" then return tostring(x) end
    local o = {}
    for i, y in ipairs(x) do o[i] = ser(y, depth + 1) end
    local keys = {}
    for k in pairs(x) do
      if not (math.type(k) == "integer" and k >= 1 and k <= #x) and k ~= "src" and k ~= "path" and k ~= "off" then keys[#keys + 1] = k end
    end
    table.sort(keys)
    for _, k in ipairs(keys) do o[#o + 1] = "[" .. lit(k) .. "]=" .. ser(x[k], depth + 1) end
    local s = "{" .. table.concat(o, ",") .. "}"
    -- deep nesting goes into H[] first (the Lua parser limits nested constructors)
    if depth > 0 and depth % 40 == 0 then n = n + 1 hoist[n] = "H[" .. n .. "]=" .. s return "H[" .. n .. "]" end
    return s
  end
  local body = ser(v, 0)
  return "local H={} " .. table.concat(hoist, " ") .. " ", body
end

function fe.items(src, path) return parse(lex(src, path)) end
function fe.units(src)
  local done
  return function()
    if done then return nil end
    done = true
    local ok, items = pcall(fe.items, src, nil)
    if not ok then
      if type(items) == "table" and items.k == "just" then local pre, body = serialize(items) return pre .. "__j.fail(" .. body .. ")" end
      error(items, 0)
    end
    local pre, body = serialize(items)
    return pre .. "__j.main(" .. body .. ")"
  end
end
return fe
