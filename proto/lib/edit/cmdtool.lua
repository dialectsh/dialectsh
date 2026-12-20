-- SPDX-License-Identifier: MIT
-- command lines (run { } and the dsh prompt) for an editor: colours, context at the cursor, quoting. Pure; must never raise. MIT
-- Positions come from the compiler itself (fe_dsh.prompttool); there is no second grammar.
local M = {}
local sub, find, match = string.sub, string.find, string.match
local CLASS = {kw = "keyword", num = "number", str = "string", sq = "string", dq = "string", var = "variable", interp = "interp", redir = "redirect",
    pipe = "operator", open = "interp", close = "interp",
  -- what block languages say inside their blocks (sql, json, sh): already the theme's names
  keyword = "keyword", comment = "comment", string = "string", number = "number", assign = "assign", option = "option", operator = "operator",
      sqlq = "variable", escape = "escape", pattern = "pattern"}
local KNOWNLUA = "keyword"

-- fe = the frontend; session = {globals, exports}
function M.scan(fe, src, cur, session)
  local ev, soft, err = fe.tool(src, session)
  local spans, names, opt = {}, {}, {}
  for _, x in ipairs(ev) do
    local c = CLASS[x[1]] if c then spans[#spans + 1] = {c, x[2], x[3]} end
    if x[1] == "word" and sub(src, x[2], x[2]) == "-" then spans[#spans + 1] = {"option", x[2], x[3]}
    elseif x[1] == "cmd" and x[4] then names[#names + 1] = {kind = "command", text = x[4], a = x[2], b = x[3], touched = cur >= x[2] and cur <= x[3] + 1}
    elseif x[1] == "word" and x[4] and x[4].text then names[#names + 1] = {kind = "path", text = x[4].text, a = x[2], b = x[3]} end
  end
  for _, d in ipairs(soft) do
    local e = match(src, "^[$]?[{]?[%a_][%w_]*()", d[1])
    if e and not (cur >= d[1] and cur <= e) then
      spans[#spans + 1] = {"error", d[1], e - 1}
    end
  end
  -- the token that stopped the compiler; not while the cursor is at it
  if err and not err.eof and err.pos and err.pos <= #src then
    local e = match(src, "^[%w_]+()", err.pos) or err.pos + 1
    if not (cur >= err.pos and cur <= e) then
      spans[#spans + 1] = {"error", err.pos, e - 1}
    end
    for p, w in src:gmatch("()([%a_][%w_]*)", err.pos) do if fe.keywords[w] and p > err.pos then spans[#spans + 1] = {"keyword", p, p + #w - 1} end end end
  for i = #spans, 1, -1 do local s = spans[i] if s[2] < 1 or s[3] > #src or s[2] > s[3] then table.remove(spans, i) end end
  return {spans = spans, names = names, ctx = M.context(fe, src, cur, session), err = err, soft = soft} end

-- text of a word as far as it is typed: value, or nil when it holds a variable
local function plain(raw)
  local o, p, q = {}, 1, ""
  while p <= #raw do local c = sub(raw, p, p)
    if q == "'" then if c == "'" then q = "" else o[#o + 1] = c end p = p + 1
    elseif c == "\\" then o[#o + 1] = sub(raw, p + 1, p + 1) p = p + 2
    elseif c == "$" then return nil, q
    elseif q == '"' then if c == '"' then q = "" else o[#o + 1] = c end p = p + 1
    elseif c == "'" or c == '"' then q = c p = p + 1
    else o[#o + 1] = c p = p + 1 end end
  return table.concat(o), q end

-- what stands before the cursor: the compiler is asked about the text up to it
function M.context(fe, src, cur, session)
  if cur < 1 then return nil end
  local pre = sub(src, 1, cur - 1)
  local ev, _, err = fe.tool(pre, session)
  local depth, stage, at, cmd, words, redir, last = 0, nil, nil, nil, {}, nil, nil
  for _, x in ipairs(ev) do local k = x[1]
    if k == "open" or (k == "interp" and sub(pre, x[2], x[3]) == "$(") then depth = depth + 1
    elseif k == "close" then depth = depth - 1 stage = nil
    elseif k == "stage" then stage, words, cmd, redir, at = x[2], {}, nil, nil, nil
    elseif k == "redir" then redir = x[3]
    elseif k == "wordat" then at = x[2]
    elseif k == "word" then words[#words + 1] = x[4].text or false at = nil last = x if redir and redir < x[2] then redir = nil end end end
  local word = match(pre, "[%a_][%w_%.]*$") or ""
  if depth > 0 and stage and not match(pre, "%${[^}]*$") then
    -- a finished word that ends at the cursor is the one being typed
    if not at and last and last[3] == #pre then at = last[2] words[#words] = nil end
    if not at and not find(sub(pre, -1), "[ \t\n|(;]") and not redir then return nil end
    local first = at or cur
    if redir and at and at > redir and find(sub(pre, redir + 1, at - 1), "^%s*$") then else if at then redir = nil end end
    local raw = sub(pre, first)
    local v = match(raw, "%$([%a_]?[%w_]*)$")
    if v and not match(raw, "\\%$[%w_]*$") then local open = match(raw, '^"') and not find(raw, '"', 2, true) or nil
      return {kind = "variable", first = cur - #v, last = cur - 1, prefix = v, open = open} end
    local text, quote = plain(raw)
    if not text then return nil end
    if #words == 0 and match(raw, "^[%a_][%w_]*=") and not redir then return nil end
    return {kind = "word", pos = redir and "redirect" or #words == 0 and "command" or "arg", words = words, prefix = text, first = first,
        last = cur - 1, quote = quote}
  end
  if err and err.code == "E1" and not match(pre, "%${[^}]*$") then return nil end -- inside an unfinished string or comment
  if word ~= "" then
    local l = ev[#ev]
    if not (l and l[3] == #pre) and not (err and err.pos and err.pos <= #pre and err.pos >= #pre - #word + 1) then
      return nil
    end
  end -- a comment
  return {kind = "lua", first = cur - #word, last = cur - 1, prefix = word, method = match(pre, "%)%s*:([%a_]*)$") ~= nil}
end

-- a word of a block with exactly this text
function M.quote(s)
  if s == "" then return "''" end
  if find(s, "^[%w_%-%./:=@%+,%%%^\128-\255]+$") and not find(s, "^[=]") and not find(s, "%-%-$") then return s end
  if not find(s, "['%z]") then return "'" .. s .. "'" end
  return '"' .. s:gsub('[\\"$`]', "\\%0") .. '"' end
return M
