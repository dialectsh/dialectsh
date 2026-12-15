-- SPDX-License-Identifier: MIT
-- dsh sublanguage `sel { … }`: the query language of spec/16 §7.2, a value of kind query. MIT
-- The text up to the closing brace is a path (.a.b, ..x, .@id, [? it.env == ${stage}]); `${ e }` binds a dsh value
-- as a key, an index or an operand, never pasted. The text is checked here when the script compiles
-- (lib/pure/selq.lua), so a bad query stops the script before it starts; the runtime compiles it once (lib/pure/dsel.lua).
-- `sel` is a soft block name (spec/16 L7): a script that declares `sel` keeps it as a name. It takes no arguments.
local sub, find = string.sub, string.find
local SQ = require("selq")
local M = {}
M.block = {soft = true, what = "query",
  parse = function(C, b)
    local src, p, a, depth = C.src, b.open + 1, b.open + 1, 0
    -- the query text, holes written as ${\0n}; segs map its offsets back to the source
    local text, segs, holes = {}, {}, {}
    local tlen = 0
    local function flush(z) if z >= a then segs[#segs + 1] = {t = tlen + 1, s = a} text[#text + 1] = sub(src, a, z) tlen = tlen + z - a + 1 end end
    while true do local c = sub(src, p, p)
      if c == "" then C.fail(b.open, "D1", "unfinished sel block", true)
      elseif c == '"' then local q = p + 1
        while true do local d = sub(src, q, q) if d == "" or d == "\n" then C.fail(p, "D1", "unfinished string", d == "") end
          if d == "\\" then q = q + 2 elseif d == '"' then break else q = q + 1 end end
        p = q + 1
      elseif c == "$" and sub(src, p + 1, p + 1) == "{" then
        flush(p - 1) if C.span then C.span("interp", p, p + 1) end
        local fr, e = C.expr(p + 1) holes[#holes + 1] = fr
        local m = "${\0" .. #holes .. "}" segs[#segs + 1] = {t = tlen + 1, s = p} text[#text + 1] = m tlen = tlen + #m
        p = e a = p
      elseif c == "{" then depth = depth + 1 p = p + 1
      elseif c == "}" then if depth == 0 then flush(p - 1) break end depth = depth - 1 p = p + 1
      else p = p + 1 end end
    local t = table.concat(text)
    local ok, r = pcall(SQ.parse, t)
    if not ok then
      if type(r) ~= "table" or not r.m then error(r, 0) end
      local at = b.open + 1
      for _, s in ipairs(segs) do if s.t <= r.pos then at = s.s + (r.pos - s.t) end end
      C.fail(math.min(at, p), "D1", "sel: " .. r.m) end
    return {text = t, holes = holes}, p + 1 end,
  lower = function(C, b, node)
    local o = C.F(b.line, "__d.sel(" .. C.q(node.text))
    for _, fr in ipairs(node.holes) do o[#o + 1] = {0, ", __d.P("} for _, x in ipairs(fr) do o[#o + 1] = x end o[#o + 1] = {0, ")"} end
    o[#o + 1] = {0, ")"} o.call = true o.kind = "query"
    return o end}
return M
