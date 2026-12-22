-- SPDX-License-Identifier: MIT
-- POSIX sh for an editor: spans to colour, context at the cursor, quoting. Pure; must never raise. MIT
-- A tolerant scanner on source positions. Whether a line is complete is asked of the real parser, never of this.
local M = {}
local sub, find, match = string.sub, string.find, string.match
local function set(s) local t = {} for w in s:gmatch("%S+") do t[w] = true end return t end
local KW, CMDKW = set"if then else elif fi for while until do done case esac in { } !", set"if then else elif while until do { !"
local CLOSER = set"fi done esac }"
-- scan(src, cur) -> {spans, names, ctx}; cur: byte position the cursor stands before (0: none)
function M.scan(src, cur)
  local spans, names, ctx = {}, {}, nil
  local n = #src
  local function span(c, a, b) if b >= a then spans[#spans + 1] = {c, a, b} end end
  local commands, word
  local function braces(p) -- after "${": to the matching }
    local d = 0
    while p <= n do local c = sub(src, p, p)
      if c == "\\" then p = p + 2 elseif c == "'" then p = (find(src, "'", p + 1, true) or n) + 1
      elseif c == "{" then d = d + 1 p = p + 1 elseif c == "}" then if d == 0 then return p + 1 end d = d - 1 p = p + 1 else p = p + 1 end end
    return n + 1 end
  local function dollar(p, st) -- at $; returns next position
    local c = sub(src, p + 1, p + 1)
    if c == "(" then
      if sub(src, p + 2, p + 2) == "(" then
        local e = find(src, "))", p + 3, true)
        local z = e and e + 1 or n span("interp", p, z) st.dyn = true
        return z + 1
      end
      span("interp", p, p + 1) local e = commands(p + 2, ")") if sub(src, e, e) == ")" then span("interp", e, e) e = e + 1 end st.dyn = true return e
    elseif c == "{" then local e = braces(p + 2) span("variable", p, e - 1)
      local nm = match(src, "^[%a_][%w_]*", p + 2) or ""
      if cur > p + 1 and cur <= p + 2 + #nm and not ctx then
        ctx = {kind = "variable", first = p + 2, last = cur - 1, prefix = sub(src, p + 2, cur - 1), brace = true, closed = sub(src, p + 2 + #nm,
            p + 2 + #nm) == "}", word = st.q == '"' and st or nil}
      end
      st.dyn = true return e end
    local nm = match(src, "^[%a_][%w_]*", p + 1) or match(src, "^[%d@*#?$!%-]", p + 1) or ""
    if nm == "" and cur ~= p + 1 then return p + 1 end
    span("variable", p, p + #nm)
    if cur >= p + 1 and cur <= p + 1 + #nm and not ctx and not find(nm, "^[%d@*#?$!%-]") then
      ctx = {kind = "variable", first = p + 1, last = cur - 1, prefix = sub(src, p + 1, cur - 1), word = st.q == '"' and st or nil}
    end
    if nm ~= "" then st.dyn = true end return p + 1 + #nm end
  local function backquote(p, st)
    span("interp", p, p)
    local e = commands(p + 1, "`")
    if sub(src, e, e) == "`" then
      span("interp", e, e) e = e + 1
    end st.dyn = true
    return e
  end
  -- a word at p: {a, b, text (nil if dynamic), quoted}; texts up to the cursor for the context
  function word(p, close)
    local st = {a = p, t = {}} local quote, pre = "", nil
    local function lit(s, at) st.t[#st.t + 1] = s end
    local function at(q) if cur == q and pre == nil then pre = table.concat(st.t) quote = st.q or "" st.predyn = st.dyn end end
    while p <= n do at(p)
      local c = sub(src, p, p)
      if find(c, "[ \t\n;&|<>()]") or (c == "`" and close == "`") then break
      elseif c == "\\" then span("escape", p, math.min(p + 1, n)) if cur == p + 1 then at(p + 1) end lit(sub(src, p + 1, p + 1)) st.quoted = true p = p + 2
      elseif c == "'" then local e = find(src, "'", p + 1, true) local z = e or n + 1 span(e and "string" or "string", p, math.min(z, n)) st.q = "'"
        if cur > p and cur <= z then
          lit(sub(src, p + 1, cur - 1)) at(cur) lit(sub(src, cur, z - 1))
        else
          lit(sub(src, p + 1, z - 1))
        end st.q = nil st.quoted = true p = z + 1
        if not e then
          st.open = "'"
        end
      elseif c == '"' then local q0 = p st.q = '"' st.quoted = true p = p + 1 local s0 = q0
        while p <= n do at(p) local d = sub(src, p, p)
          if d == '"' then break
        elseif d == "\\" and find(src, '^[$`"\\\n]', p + 1) then
          span("string", s0, p - 1) span("escape", p, p + 1) lit(sub(src, p + 1, p + 1)) p = p + 2 s0 = p
          elseif d == "$" then span("string", s0, p - 1) p = dollar(p, st) s0 = p
          elseif d == "`" then span("string", s0, p - 1) p = backquote(p, st) s0 = p
          else lit(d) p = p + 1 end end
        if p > n then at(p) span("string", s0, n) st.open = '"' else span("string", s0, p) end st.q = nil p = p + 1
      elseif c == "$" then p = dollar(p, st)
      elseif c == "`" then p = backquote(p, st)
      elseif c == "*" or c == "?" or c == "[" then span("pattern", p, p) lit(c) st.glob = true p = p + 1
    else
      local s = match(src, "^[^ \t\n;&|<>()\\'\"$`*?%[]+", p)
      if cur > p and cur < p + #s then
        lit(sub(s, 1, cur - p)) at(cur) lit(sub(s, cur - p + 1))
      else
        lit(s)
      end p = p + #s
    end
  end
    if p > n + 1 then p = n + 1 end
    at(p)
    st.b = p - 1 st.text = not st.dyn and table.concat(st.t) or nil
    if cur >= st.a and cur <= p and not ctx then
      ctx = {kind = "word", first = st.a, last = cur - 1, prefix = pre or "", quote = quote ~= "" and quote or (st.open and cur > n and st.open) or "",
          dynamic = st.predyn, raw = sub(src, st.a, cur - 1)} st.ctx = ctx
    end
    return st, p end
  local here = {}
  local function heredocs(p) -- p: first byte after the line end
    for _, h in ipairs(here) do
      while p <= n do local e = find(src, "\n", p, true) or n + 1 local l = sub(src, p, e - 1) if h.strip then l = l:gsub("^\t+", "") end
        if l == h.delim then span("redirect", p, e - 1) p = e + 1 break end span("string", p, e - 1) p = e + 1 end end
    here = {} return math.min(p, n + 1) end
  -- a list of commands; stops at `close` outside words
  function commands(p, close)
    local cmdpos, words, mode, redir = true, {}, nil, nil   -- mode: "for" "in" "case" "pat" "func"
    local function reset() cmdpos, words, redir = true, {}, nil end
    while p <= n + 1 do
      p = match(src, "^[ \t]*()", p)
      if cur > 0 and cur == p and (p > n or find(src, "^[\n;&|)`]", p)) and not ctx then
        ctx = {kind = "word", first = p, last = p - 1, prefix = "", quote = "", raw = "", words = words,
            pos = redir and "redirect" or (mode == "for" and "name") or (cmdpos and "command") or "arg"}
      end
      if p > n then return p end
      local c = sub(src, p, p)
      if c == "\n" then p = p + 1 if #here > 0 then p = heredocs(p) end if mode ~= "pat" then reset() end
      elseif c == "\\" and sub(src, p + 1, p + 1) == "\n" then p = p + 2
    elseif c == "#" then
      local e = (find(src, "\n", p, true) or n + 1) span("comment", p, e - 1)
      if cur > p and cur <= e and not ctx then
        ctx = {kind = "comment"}
      end p = e
      elseif c == close then return p
      elseif mode == "pat" and (c == "(" or c == "|") then span("operator", p, p) p = p + 1
      elseif mode == "pat" and c == ")" then span("operator", p, p) p = p + 1 mode = "body" reset()
      elseif c == ";" and find(src, "^;[;&|]", p) then
        local len = sub(src, p, p + 2) == ";;&" and 3 or 2
        span("operator", p, p + len - 1)
        p = p + len
        mode = "pat"
    elseif find(c, "[;&|]") then
      local o = match(src, "^&&", p) or match(src, "^||", p) or c span("operator", p, p + #o - 1) p = p + #o reset()
      if mode ~= "body" then
        mode = nil
      end
    elseif c == "(" then
      if not cmdpos and #words == 1 and find(src, "^%([ \t]*%)", p) then
        local e = find(src, ")", p, true) span("operator", p, e) p = e + 1 reset()
        else span("operator", p, p) p = commands(p + 1, ")") if sub(src, p, p) == ")" then span("operator", p, p) p = p + 1 end cmdpos = false end
      elseif c == ")" then span("error", p, p) p = p + 1
      elseif find(src, "^%d*[<>]", p) then local d, op = match(src, "^(%d*)([<>][<>&|%-]*)", p)
        if op:sub(1, 3) == "<<-" or op:sub(1, 3) == "<<<" then
          op = op:sub(1, 3)
        else
          op = op:sub(1, 2)
          if not set"<< >> <& >& >| <>"[op] then op = op:sub(1, 1) end
        end
        span("redirect", p, p + #d + #op - 1) p = p + #d + #op redir = op
      else
        local st, e = word(p, close)
        if e == p then p = p + 1 else
        local cx = st.ctx
        local function where(pos) if cx then cx.pos = pos cx.words = {table.unpack(words)} cx.after = sub(src, e, e) end end
        local raw = sub(src, p, e - 1)
        if redir then
          where("redirect")
          if redir == "<<" or redir == "<<-" then
            here[#here + 1] = {delim = st.text or raw, strip = redir == "<<-"}
          elseif redir ~= "<<<" and not st.dyn then
            names[#names + 1] = {kind = "path", a = p, b = e - 1, text = st.text}
          end redir = nil
        elseif mode == "for" then where("name") span("variable", p, e - 1) mode = "in"
        elseif mode == "in" and raw == "in" then span("keyword", p, e - 1) mode = nil cmdpos = false words = {"for"} where("keyword")
        elseif mode == "in" and raw == "do" then span("keyword", p, e - 1) mode = nil cmdpos = true
        elseif mode == "case" then where("arg") mode = "casein"
        elseif mode == "casein" and raw == "in" then span("keyword", p, e - 1) mode = "pat"
        elseif mode == "pat" then if raw == "esac" then span("keyword", p, e - 1) mode = nil cmdpos = false end where("arg")
        elseif cmdpos and KW[raw] then span("keyword", p, e - 1) where("command")
          if raw == "for" then
            mode = "for"
          elseif raw == "case" then
            mode = "case"
          elseif CMDKW[raw] then
            cmdpos = true
          else
            cmdpos = false words = {}
            if CLOSER[raw] then
              words = {raw}
            end
          end
        elseif cmdpos and find(raw, "^[%a_][%w_]*%+?=") then local q = #match(raw, "^[%a_][%w_]*%+?=")
          span("assign", p, p + q - 1)
          if cx then
            if cx.first + q <= cur then
              cx.first = cx.first + q cx.prefix = cx.prefix:sub(q + 1) cx.raw = cx.raw:sub(q + 1) where("path")
            else
              where("command")
            end
          end
      elseif cmdpos then
        cmdpos = false words = {st.text or false} where("command") names[#names + 1] = {kind = "command", a = p, b = e - 1, text = st.text, touched = cx ~= nil}
          if cx then cx.words = {} end
        else where("arg")
          if st.text and not st.quoted and find(st.text, "^%-") then
            if not st.glob then
              span("option", p, e - 1)
            end
          elseif st.text and not st.glob then
            names[#names + 1] = {kind = "path", a = p, b = e - 1, text = st.text}
          end
          words[#words + 1] = st.text or false end
        p = e end
      end
    end
    return p end
  local p = 1
  while p <= n do p = commands(p, nil) if p <= n then p = p + 1 end end
  if cur > 0 and n == 0 then ctx = {kind = "word", first = 1, last = 0, prefix = "", quote = "", raw = "", words = {}, pos = "command"} end
  table.sort(spans, function(x, y) return x[2] < y[2] end)
  return {spans = spans, names = names, ctx = ctx} end

-- text written as one word. quote: the quote the user has opened; tilde: keep a leading ~ active
function M.quote(text, quote, tilde)
  if quote == "'" then return "'" .. text:gsub("'", "'\\''") end                -- open: the caller closes it
  -- Escape ! outside double quotes so history leaves it alone and the word loses the backslash.
  if quote == '"' and not find(text, "\n") then return '"' .. text:gsub('["\\$`]', "\\%0"):gsub("!", '"\\!"') end
  local lead = "" if tilde and find(text, "^~") then lead = match(text, "^~[^/]*") text = sub(text, #lead + 1) end
  if find(text, "[%c\127]") or text == "" then return lead .. "'" .. text:gsub("'", "'\\''") .. "'", true end
  return lead .. text:gsub("[^%w_@%%+=:,./\128-\255-]", "\\%0") end
return M
