-- SPDX-License-Identifier: MIT
-- dsh sublanguage `jq { … }` and `jq(input) { … }`: a jq filter over dsh values, run by the in-process jq. MIT
-- The input value goes in as JSON (none: null input); `${ e }` binds a dsh value as a jq variable (--argjson), never
-- as filter text; `$name` stays jq's own. The result is the list of the filter's outputs, as dsh values.
local sub, find = string.sub, string.find
local M = {}
M.block = {args = true,
  parse = function(C, b)
    if b.args and #b.args ~= 1 then C.fail(b.at, "Q1", "jq(input) takes one value") end
    local src, p, a, depth, parts = C.src, b.open + 1, b.open + 1, 0, {strays = {}}
    local uses = {}
    local function flush(z) if z >= a then parts[#parts + 1] = {t = "lit", s = sub(src, a, z), at = a} end end
    while true do local c = sub(src, p, p)
      if c == "" then C.fail(b.open, "Q1", "unfinished jq block", true)
      elseif c == '"' then local q = p + 1
        while true do local d = sub(src, q, q) if d == "" then C.fail(p, "Q1", "unfinished string", true) end
          if d == "\\" then q = q + 2 elseif d == '"' then break else q = q + 1 end end
        p = q + 1
      elseif c == "#" then p = find(src, "\n", p, true) or #src + 1
      elseif c == "$" and sub(src, p + 1, p + 1) == "{" then
        flush(p - 1) if C.span then C.span("interp", p, p + 1) end
        local fr, e = C.expr(p + 1) parts[#parts + 1] = {t = "val", frag = fr, at = p} p = e a = p
      elseif c == "$" and find(src, "^[%a_]", p + 1) then local n = string.match(src, "^[%a_][%w_]*", p + 1) uses[#uses + 1] = {n = n, at = p} p = p + 1 + #n
      elseif c == "{" then depth = depth + 1 p = p + 1
      elseif c == "}" then if depth == 0 then flush(p - 1) break end depth = depth - 1 p = p + 1
      else p = p + 1 end end
    -- $name that the filter does not bind (as $x, def f($x)) and the script has: jq's undefined variable, not the value
    -- the host refuses it when the name is the script's
    local text, own = sub(src, b.open + 1, p - 1), {ENV = true, __loc__ = true, __prog_args = true}
    -- the patterns are read with the strings emptied: a '|' in a quoted key ({"a|b": $n}) does not end one
    local bare, i = {}, 1
    while i <= #text do local q = find(text, '"', i, true) if not q then bare[#bare + 1] = sub(text, i) break end
      bare[#bare + 1] = sub(text, i, q) local e = q + 1
      while e <= #text and sub(text, e, e) ~= '"' do e = e + (sub(text, e, e) == "\\" and 2 or 1) end
      bare[#bare + 1] = '"' i = e + 1 end
    bare = table.concat(bare)
    -- the binding of "as": $x, a [ ] or { } pattern, and ?// alternatives; not what follows it, as reduce/foreach's
    -- (init; update)
    for q in bare:gmatch("%f[%w_]as%s*()") do
      while true do local pat
        if bare:find("^%$[%a_]", q) then pat = bare:match("^%$[%a_][%w_]*", q)
        elseif bare:find("^[%[{]", q) then local open, close = bare:sub(q, q), bare:sub(q, q) == "[" and "]" or "}" local depth, e = 0, q
          while e <= #bare do
            local c = bare:sub(e, e)
            if c == open then
              depth = depth + 1
            elseif c == close then
              depth = depth - 1
              if depth == 0 then
                break
              end
            end e = e + 1
          end
          pat = bare:sub(q, e) end
        if not pat then break end
        for n in pat:gmatch("%$([%a_][%w_]*)") do own[n] = true end
        q = bare:match("^%s*%?//%s*()", q + #pat) if not q then break end end end
    for ps in bare:gmatch("def%s+[%a_][%w_]*%s*%(([^)]*)%)") do for n in ps:gmatch("%$([%a_][%w_]*)") do own[n] = true end end
    for _, u in ipairs(uses) do if not own[u.n] then parts.strays[#parts.strays + 1] = {n = u.n, at = u.at, code = "Q2",
      hint = "$" .. u.n .. " in jq { } is jq's own variable (not defined here), not the script's " .. u.n .. "; a script value goes in as ${" .. u.n .. "}"}
    end
  end
    return parts, p + 1 end,
  -- dialectsh --check: the filter with a value's place held by its variable, as it runs (lib/runtime.lua R.blockcheck)
  verify = function(b, parts) return {lang = "jq", line = b.line, parts = parts} end,
  lower = function(C, b, parts)
    local o = C.J(C.F(b.line, "__d.B.jq.run(" .. b.line .. ", " .. (b.args and "true" or "false") .. ", "), b.args and b.args[1] or "nil")
    for _, x in ipairs(parts) do
      if x.t == "lit" then
        o[#o + 1] = {0, ", " .. C.q(x.s)}
      else
        o[#o + 1] = {0, ", __d.P("}
        for _, p in ipairs(x.frag) do
          o[#o + 1] = p
        end o[#o + 1] = {0, ")"}
      end
    end
    o[#o + 1] = {0, ")"} o.call = true o.kind = "list"
    return o end}
return M
