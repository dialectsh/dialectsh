-- SPDX-License-Identifier: MIT
-- dsh sublanguage `sql { … }`: SQLite's own dialect; dsh values become bound parameters, never text. MIT
-- new(H) -> {parse = parse(p) -> parts, next position}   (p just after the opening '{')
-- parts: {t = "lit", s = text, line = l} and {t = "val", frag = f, line = l}
-- H: src, lineof(p), fail(p, code, m, eof), span or nil, name(n, p) -> frag, expr(p) -> frag, position after '}'
local sub, find, match = string.sub, string.find, string.match
local M = {}
local KEY = {}
for w in ("select from where and or not null is in like glob between group by order having limit offset insert into values update set delete create table view index drop alter add column primary key unique default references join left inner outer cross on as distinct union all except intersect case when then else end exists begin commit rollback with recursive asc desc pragma integer text real blob if replace returning"):gmatch("%S+") do
  KEY[w] = true
end
function M.new(H)
  local src, lineof, fail, span = H.src, H.lineof, H.fail, H.span
  -- a value where SQLite needs a name: after these words, or next to a '.', a bound value is a
  -- syntax error at run time, or (order by, group by) a constant that quietly does nothing
  local NAMEWORD = {from = true, join = true, into = true, update = true, table = true, index = true, view = true, trigger = true, as = true, by = true}
  -- t1, t2: the last two significant tokens before the '$' (comments and white space are not), lower case for a word
  -- p: the '$'; e: just after the value
  local function namepos(p, e, t1)
    if t1 == "." or NAMEWORD[t1] or sub(src, e, e) == "." then
      fail(p, "S5", "a value here stands where SQLite needs a name (a table, column or alias"
          .. (t1 == "by" and "; ordering by a bound value orders by a constant" or "")
          .. "); values are bound, never pasted into the SQL: write the name in the block")
    end
  end
  local function parse(p0)
    local parts, p, depth, a = {strays = {}}, p0, 0, p0
    local t1, t2, candidate
    local function tok(t)
      -- A sole IN parameter can bind a list. Wait for the next significant token
      -- so that SQL comments on either side of the parameter count as whitespace.
      if candidate then candidate.inl = t == ")" end
      candidate = t == "$" and t1 == "(" and t2 == "in" and parts[#parts]
      t2 = t1
      t1 = t
    end
    local function flush(z) if z >= a then parts[#parts + 1] = {t = "lit", s = sub(src, a, z), line = lineof(a)} end end
    local function quoted(p, close, what)       -- p at the opening character; SQL doubles the quote to escape it
      local q = p + 1
      while true do local e = find(src, close, q, true) if not e then fail(p, "S1", "unfinished " .. what, true) end
        if close ~= "]" and sub(src, e + 1, e + 1) == close then q = e + 2 else if span then span("sqlq", p, e) end return e + 1 end end end
    while true do
      local c = sub(src, p, p)
      if c == "" then fail(p0 - 1, "S1", "unfinished sql block", true)
      elseif c == "'" then local s0 = p p = quoted(p, "'", "string") tok("'")
        -- '%$name%': text in SQL's quotes, not a value; the host refuses it when name is the script's
        for at, n in sub(src, s0, p - 1):gmatch("()%$([%a_][%w_]*)") do parts.strays[#parts.strays + 1] = {n = n, at = s0 + at - 1, code = "S6",
          hint = "$" .. n .. " inside SQL quotes is text, not the script's " .. n .. "; values are bound outside the quotes: '%' || $" .. n
              .. " || '%' (|| joins text in SQL)"}
        end
      elseif c == '"' then p = quoted(p, '"', "quoted name") tok('"')
      elseif c == "`" then p = quoted(p, "`", "quoted name") tok('"')
      elseif c == "[" then p = quoted(p, "]", "quoted name") tok('"')
      elseif c == "-" and sub(src, p + 1, p + 1) == "-" then local e = find(src, "\n", p, true) or #src + 1 if span then span("comment", p, e - 1) end p = e
    elseif c == "/" and sub(src, p + 1, p + 1) == "*" then
      local _, e = find(src, "*/", p + 2, true)
      if not e then
        fail(p, "S1", "unfinished comment", true)
      end
      if span then
        span("comment", p, e)
      end p = e + 1
      elseif c == "{" then depth = depth + 1 p = p + 1 tok("{")
      elseif c == "}" then if depth == 0 then flush(p - 1) return parts, p + 1 end depth = depth - 1 p = p + 1 tok("}")
      elseif c == "$" then
        local n = match(src, "^[%a_][%w_]*", p + 1)
        if sub(src, p + 1, p + 1) == "{" then
          flush(p - 1) if span then span("interp", p, p + 1) end
          if find(src, "^%s*}", p + 2) then fail(p, "S2", "empty ${ }") end
          local fr, e = H.expr(p + 1) namepos(p, e, t1) parts[#parts + 1] = {t = "val", frag = fr, line = lineof(p), nl = select(2, sub(src, p,
              e - 1):gsub("\n", ""))} p = e a = p tok("$")
        elseif n then
          flush(p - 1) if span then span("var", p, p + #n, n) end namepos(p, p + 1 + #n, t1)
          parts[#parts + 1] = {t = "val", frag = H.name(n, p), line = lineof(p)} p = p + 1 + #n a = p tok("$")
        else fail(p, "S2", "'$' needs a name or '{'; a dollar as text belongs in SQL quotes") end
      elseif c == "?" or ((c == ":" or c == "@") and find(src, "^[%a_]", p + 1)) then
        fail(p, "S3", "the block binds its own parameters: write $name or ${ expression }")
      elseif find(c, "[%a_]") then
        -- words: SQL keywords get the keyword colour
        local w = match(src, "^[%a_][%w_]*", p) if span and KEY[w:lower()] then span("keyword", p, p + #w - 1) end p = p + #w tok(w:lower())
      elseif find(c, "%d") then local n = match(src, "^%d+%.?%d*", p) if span then span("num", p, p + #n - 1) end p = p + #n tok("0")
      else if not find(c, "%s") then tok(c) end p = p + 1 end
    end
  end
  return {parse = parse}
end

-- sql { … } and sql(db) { … }: __d.sql(db, line, text, __d.P(value), text, …); text pieces keep their lines
-- sql(db) { … }.toTable(types = …), .toStream(…): __d.sqltable(method, types, db, line, …), the rows of the last
-- statement as a Table or a TableStream (spec/16 §15.8)
-- sql(a = t1, b = t2) { … }: __d.sqlover({names}, {tables}, line, …), SQL over tables in a fresh in-memory database
local TMETHODS = {toTable = "Table", toStream = "TableStream"}
M.block = {args = true, methods = TMETHODS, chainopts = {toTable = {"types"}, toStream = {"types"}},
  named = {check = function(n) if n:find("^__") then return "a table name of sql(name = t) is no internal name" end end},
  parse = function(C, b)
    if b.named then
      if b.args and #b.args > 0 then
        C.fail(b.at, "S4", "sql(db, name = t) is refused: SQL over tables runs in a fresh in-memory database, so it takes tables by name only, sql(a = t) { … }; to put a table into db write t.toSqlite(db, \"name\")")
      end
      -- SQLite ignores case in names: two tables whose names differ only in case would be one
      local low = {}
      for _, x in ipairs(b.named) do local l = x.n:lower()
        if low[l] and low[l] ~= x.n then
          C.fail(b.at, "S4", "sql(" .. low[l] .. " = …, " .. x.n .. " = …): the two names are one table to SQLite, which ignores case; rename one")
        end
        low[l] = x.n end
    elseif b.args and #b.args ~= 1 then C.fail(b.at, "S4", "sql(db) takes one database") end
    local S = M.new{src = C.src, lineof = C.lineof, fail = C.fail, span = C.span, name = C.name, expr = C.expr}
    return S.parse(b.open + 1) end,
  lower = function(C, b, parts, chain)
    local F, J, q = C.F, C.J, C.q
    -- SQL offsets start inside the brace, after a possibly multiline sql(db).
    local start = parts[1] and parts[1].line or b.line
    chain = chain or {}
    local o
    -- the call's head; the text pieces and values follow
    if b.named then
      o = F(b.line, "__d.sqlover({")
      for i, x in ipairs(b.named) do o = J(o, (i > 1 and ", " or "") .. q(x.n)) end
      o = J(o, "}, {")
      for i, x in ipairs(b.named) do o = J(o, i > 1 and ", " or "", x.f) end
      o = J(o, "}, " .. start)
    elseif #chain > 0 then
      local c = chain[1]
      if #chain > 1 then
        C.fail(chain[2].at, "S4", "'." .. chain[2].n .. "' after '." .. c.n .. "()': chain it on the result, (sql(db) { … }." .. c.n .. "())."
            .. chain[2].n .. "(…)")
      end
      if #c.args > 0 then C.fail(c.at, "S4", "'." .. c.n .. "()' takes only types = …") end
      local ty
      for _, x in ipairs(c.args.named or {}) do if x.n == "types" then ty = x.f end end
      o = J(F(b.line, "__d.sqltable(" .. q(c.n) .. ", "), ty or "nil", ", ", b.args and b.args[1] or "nil", ", " .. start)
    else
      -- a for loop gets the rows one at a time
      o = J(F(b.line, b.ctx == "iterate" and "__d.sqlrows(" or "__d.sql("), b.args and b.args[1] or "nil", ", " .. start)
    end
    for _, x in ipairs(parts) do
      if x.t == "lit" then
        local ln = x.line
        for piece, nl in x.s:gmatch("([^\n]*)(\n?)") do
          if piece == "" and nl == "" then break end
          o[#o + 1] = {0, ", "} o[#o + 1] = {ln, q(piece .. nl)}
          if nl ~= "" then ln = ln + 1 end
        end
      else o[#o + 1] = {0, x.inl and ", __d.PI(" or ", __d.P("} for _, p in ipairs(x.frag) do o[#o + 1] = p end o[#o + 1] = {0, ")"}
        if (x.nl or 0) > 0 then o[#o + 1] = {0, ", " .. q(string.rep("\n", x.nl))} end end   -- the SQL text keeps the lines the ${ } took
    end
    o[#o + 1] = {0, ")"}
    -- sql(a = t) { … }.toStream(): a method of the Table it gives
    if b.named then for _, c in ipairs(chain) do
      local args = {}
      for _, a in ipairs(c.args) do args[#args + 1] = a end
      local box
      if c.args.named then
        box = F(0, "__d.N(")
        for i, x in ipairs(c.args.named) do
          box = J(box, (i > 1 and ", " or "") .. q(x.n) .. ", ", x.f)
        end box = J(box, ")") args[#args + 1] = box
      end
      local f = J(F(b.line, "__d.m("), o, ", " .. q(c.n))
      for _, a in ipairs(args) do f = J(f, ", ", a) end
      o = J(f, ")") end end
    o.call = true if b.ctx ~= "iterate" and not b.named and #chain == 0 then o.kind = "list" end
    return o end}
return M
