-- SPDX-License-Identifier: MIT
-- Script-side style definitions and queries. Keep equal weights in definition order.
local J = R.need("zsh_opts")
local function weight(pattern)
  local total = 0
  for field in (pattern .. ":"):gmatch("([^:]*):") do
    if field == "*" then total = total + 1
    elseif field:find("[*?%[%(<>|~#^]") then total = total + 2
    else total = total + 3 end
  end
  return total
end

local function lookup(S, entries, context)
  for _, e in ipairs(entries or {}) do
    if J.pmatch(S, J.zp(S, e.pattern), context) then
      if not e.eval then return e.values end
      local saved = S.vars.reply
      S.vars.reply = nil
      local ok, st = pcall(J.BB.eval, S, {"eval", table.concat(e.values, " ")})
      local reply = J.Z.get(S, "reply")
      S.vars.reply = saved
      if not ok then error(st, 0) end
      if st == 0 and reply then return type(reply) == "table" and reply or {reply} end
    end
  end
end

local function listing(styles, commands, context, key)
  local names = {}
  for name in pairs(styles) do
    if not key or key == name then names[#names + 1] = name end
  end
  table.sort(names)
  local function q(v) return J.quote(v, v:find("%c") and "+" or "-") end
  for _, name in ipairs(names) do
    if not commands then vp.write(1, name .. "\n") end
    for _, e in ipairs(styles[name]) do
      if not context or e.pattern == context then
        local line = {}
        if commands then
          line[1] = e.eval and "zstyle -e" or "zstyle"
          line[2], line[3] = q(e.pattern), q(name)
        else
          line[1] = (e.eval and "(eval)  " or "        ") .. e.pattern
        end
        for _, v in ipairs(e.values) do line[#line + 1] = q(v) end
        vp.write(1, table.concat(line, " ") .. "\n")
      end
    end
  end
  return 0
end

-- Unlike a normal lookup, -g inspects literal definitions without evaluating them.
local function definitions(S, styles, dest, pattern, key)
  if not dest then return 1 end
  local result, seen, found = {}, {}, false
  for name, entries in pairs(styles) do
    if not key or key == name then
      for _, entry in ipairs(entries) do
        if key and entry.pattern == pattern then
          result, found = entry.values, true
        elseif not key and (not pattern or pattern == entry.pattern) then
          local value = pattern and name or entry.pattern
          if not seen[value] then
            result[#result + 1] = value
            seen[value] = true
          end
        end
      end
    end
  end
  if not key then table.sort(result) end
  J.X.setarr(S, dest, false, function() return result end)
  return (key and not found) and 1 or 0
end

local truth = {yes = true, on = true, ["true"] = true, ["1"] = true}
return function(S, a)
  local flag = (a[2] or ""):match("^%-.*")
  local i = flag and 3 or 2
  local context, name, arg = a[i], a[i + 1], a[i + 2]
  S.zstyles = S.zstyles or {}
  local styles = S.zstyles
  if flag == "-g" then return definitions(S, styles, context, name, arg) end
  if flag == "-L" or not flag and not context then return listing(styles, flag, context, name) end
  if flag == "-d" then
    for key, entries in pairs(styles) do
      if not name or key == name then
        for k = #entries, 1, -1 do
          if not context or entries[k].pattern == context then table.remove(entries, k) end
        end
        if #entries == 0 then styles[key] = nil end
      end
    end
    return 0
  end
  if not name then return 1 end
  if not flag or flag == "--" or flag == "-e" then
    local entries = styles[name] or {}
    styles[name] = entries
    local e = {pattern = context, weight = weight(context), eval = flag == "-e",
      values = table.move(a, i + 2, #a, 1, {})}
    for k, old in ipairs(entries) do
      if old.pattern == context then entries[k] = e return 0 end
      if old.weight < e.weight then table.insert(entries, k, e) return 0 end
    end
    entries[#entries + 1] = e
    return 0
  end
  local vals = lookup(S, styles[name], context)
  local yes = vals and #vals == 1 and truth[vals[1]]
  if flag == "-t" or flag == "-T" then
    if not vals then return flag == "-T" and 0 or 2 end
    if not arg then return yes and 0 or 1 end
    for k = i + 2, #a do
      for _, v in ipairs(vals) do if v == a[k] then return 0 end end
    end
    return 1
  end
  if not arg then return 1 end
  if flag == "-m" then
    local pat = J.zp(S, arg)
    for _, v in ipairs(vals or {}) do if J.pmatch(S, pat, v) then return 0 end end
    return 1
  elseif flag == "-a" then
    J.X.setarr(S, arg, false, function() return vals or {} end)
  elseif flag == "-b" then
    J.X.assign(S, arg, nil, false, yes and "yes" or "no")
    return yes and 0 or 1
  elseif flag == "-s" then
    J.X.assign(S, arg, nil, false, table.concat(vals or {}, a[i + 3] or " "))
  else J.refuse(S, "zstyle " .. flag) end
  return vals and 0 or 1
end
