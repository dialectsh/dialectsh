-- SPDX-License-Identifier: MIT
-- rt/bash_lvname.lua: names of variables and array elements given as text at run time (the operands of printf -v,
-- read, unset, test -v and declare, the targets of name references and ${!name}): where a subscript ends, whether the
-- text names an element, and the expansion of its subscript.
local sub, match, find, byte = string.sub, string.match, string.find, string.byte
local CLOSER = {["["] = "]", ["("] = ")", ["{"] = "}"}
-- The place of the ] that closes the [ at i, or nil. Quotes, backslashes, `...`, $(...) and ${...} are stepped over
-- as in bash: a key such as it's leaves its quote open, so the text names no element. (plain, zsh: the key's own quotes
-- are characters like any other.) One pass, with a stack of what is open, so that hostile text costs neither time nor
-- the stack.
local function close(s, i, plain)
  local open, depth = {"]"}, 1
  i = i + 1
  while true do
    i = find(s, "[]\\'\"`$%[(){}]", i)
    if not i then return nil end
    local c, top = sub(s, i, i), open[depth]
    if c == "\\" then
      i = i + 1
    elseif c == top then
      depth = depth - 1
      if depth == 0 then return i end
    elseif top == "`" or plain and depth == 1 and (c == "'" or c == '"') then
      -- (in `...`: up to the closing one, whatever is there)
    elseif c == "'" then
      if top ~= '"' then
        i = find(s, "'", i + 1, true)
        if not i then return nil end
      end
    elseif c == '"' or c == "`" then
      depth = depth + 1
      open[depth] = c
    elseif c == "$" then
      local closer = CLOSER[sub(s, i + 1, i + 1)]
      if closer and closer ~= "]" then
        depth = depth + 1
        open[depth] = closer
        i = i + 1
      end
    elseif top ~= '"' and CLOSER[c] == top then
      depth = depth + 1
      open[depth] = top
    end
    i = i + 1
  end
end
-- s: a variable's name, or an element's whose subscript (not empty) closes at its end
local function refname(s, plain)
  local _, last = find(s, "^[%a_][%w_]*")
  if not last then return false end
  if last == #s then return true end
  if byte(s, last + 1) ~= 91 or #s < last + 3 or byte(s, -1) ~= 93 then return false end
  return close(s, last + 1, plain) == #s
end
-- (a, i: the command's words and which of them s is: one that keyfields marked is an element by how it was written)
local function valid(S, s, a, i)
  local n = match(s, "^([%a_][%w_]*)%[")
  -- An already expanded associative key can contain unmatched quotes or an open bracket. Its first ] ends it, but in a
  -- word written name[...], where the key is all up to the last one, bash.
  if n and S.shopt.array_expand_once and (S.vars[R.bx.deref(S, n)] or {}).A then
    local word = a and a.literalKeys and a.literalKeys[i] == s
    return #s > #n + 2 and (word and byte(s, -1) == 93 or find(s, "]", 1, true) == #s)
  end
  return refname(s, S.zsh)
end

-- The expansion of a subscript given as text. One that does not parse, $(if), fails the command line it is in, told
-- (bash): the text can come from data, and must not end the script.
local cache = {}
local function compile(S, ix, assoc, plain, indexed)
  local ok, code = pcall(R.frontend("bash").subscript, ix, assoc, plain, indexed)
  if ok then return code and load(code, "=subscript", "t", R.genv)() end
  local m = type(code) == "table" and code.m or code
  R.bx.say(S, type(m) == "string" and m or ix .. ": bad array subscript")
  error({k = "abort", n = 1}, 0)
end
-- What the expansions of a subscript run (another $(( )), a function in $( )) is arithmetic of its own: the rules of let
-- and of an integer's value (S.inlet), how deep in variables' texts the subscript stands (S.abase, for S.adepth, which
-- goes on counting for its limit) and the name of the command in messages (S.errpfx) are not for it.
local function run(S, f)
  local inlet, base, pfx = S.inlet, S.abase, S.errpfx
  S.inlet, S.abase, S.errpfx = nil, S.adepth, nil
  local ok, text, marks = pcall(f, S)
  S.inlet, S.abase, S.errpfx = inlet, base, pfx
  if ok then return text, marks end
  -- (the error of an expansion, 1/0 in $(( )), ends the line as for any command: not told as let's own)
  if type(text) == "table" and text.k == "abort" then text.arith = nil end
  error(text, 0)
end
-- tilde: a leading ~ is expanded; plain (zsh): quotes are the key's own, and so is a backslash that quotes nothing: it
-- does before $ ` \ and the brackets. indexed: the text is an indexed array's arithmetic, with the quotes of $'...'; its
-- marks come second (rt/bash_marks.lua).
local function expand(S, ix, tilde, plain, indexed)
  if not tilde and not find(ix, plain and "[$`\\]" or "[$`'\"\\]") then return ix end
  local key = R.bx.lockey(S, ix) .. (plain and "\0z" or tilde and "\0" or "") .. (indexed and "\0q" or "") .. ix
  local f = cache[key]
  if not f then
    f = compile(S, ix, tilde, plain, indexed)
    if f and #ix < 4096 then cache[key] = f end
  end
  if not f then return ix end
  return run(S, f)
end
-- Whether key is an associative array's empty one, which bash refuses and zsh takes
local function emptykey(S, n, key)
  return key == "" and not S.zsh and (S.vars[R.bx.deref(S, n)] or {}).A
end
-- The key of an associative array's element (an indexed one's number, as text) from the subscript's text. One that
-- expands to nothing is a bad subscript, told with the element as it was given.
local function elemkey(S, n, ix, spell, raw)
  local key = R.bx.aindex(S, n, ix, raw, true)
  if emptykey(S, n, key) then
    R.bx.say(S, (spell or n .. "[" .. ix .. "]") .. ": bad array subscript")
    error({k = "abort", n = 1, badix = true}, 0)
  end
  return key
end

-- Assigns v to the element key of n, whose subscript was written as spell (name[text]): a bad one is told with that
-- spelling, and a variable the assignment would have made is not left behind (bash).
local function assignel(S, n, spell, key, append, v)
  local X = R.bx
  local tn = X.deref(S, n)
  local had = tn and S.vars[tn] ~= nil
  local sp = S.ixspell
  S.ixspell = spell
  local ok, e = pcall(X.assign, S, n, key, append, v)
  S.ixspell = sp
  if ok then return end
  local made = not had and tn and S.vars[tn]
  if type(e) == "table" and e.badix and made and made.v == nil and not made.a and not made.A then S.vars[tn] = nil end
  error(e, 0)
end

-- What wait -p does with its operand. waitname: a reference to an element, or to a name that is not set, is itself unset
-- and takes the job's id; its key is not looked at. waitset: the id goes to the element ix of n. A subscript that is none
-- is told and nothing set; wait's status stays the job's. (bash)
local function waitname(S, n)
  local d, ix = R.bx.deref(S, n)
  local own = ix or d ~= n and not S.vars[d]
  R.bx.BB.unset(S, {"unset", own and "-n" or "-v", n})
end
local function waitset(S, n, ix, id)
  local X = R.bx
  local assoc = (S.vars[X.deref(S, n)] or {}).A
  if (ix == "@" or ix == "*") and not assoc then return X.say(S, n .. "[" .. ix .. "]: bad array subscript") end
  local ok, e = pcall(function()
    -- (under array_expand_once its expansions are done: expanded again, code from data would run)
    local key
    if S.shopt.array_expand_once then key = assoc and ix or X.aindex(S, n, ix) else key = elemkey(S, n, ix) end
    assignel(S, n, n .. "[" .. ix .. "]", key, false, id)
  end)
  if not ok and not (type(e) == "table" and (e.badix or e.badnm)) then error(e, 0) end
end

-- ${r:=x}, r a reference to an element: the array's name and the key, expanded once for the assignment and for what
-- the expansion gives (bash); any other name as it is
local function refelem(S, n)
  if not (S.vars[n] or {}).n then return n end
  local d, ix = R.bx.deref(S, n)
  if not ix then return n end
  return d, elemkey(S, d, ix, nil, true)
end

-- What read and printf -v assign to, given name n: under array_expand_once a reference to an element is that element,
-- its key as it stands (nil: that is no name, told)
local function target(S, n, who)
  if not S.shopt.array_expand_once or S.zsh or not (S.vars[n] or {}).n then return n end
  local d, ix = R.bx.deref(S, n)
  if not ix then return n end
  n = d .. "[" .. ix .. "]"
  if valid(S, n) then return n end
  R.bx.say(S, who .. ": `" .. n .. "': not a valid identifier")
end

-- unset map["$key"] has already expanded the key between bare brackets.
-- Keep that distinction from unset 'map[$key]' until the builtin runs. (command before it changes nothing,
-- but command -p or -- does, bash)
-- element, under array_expand_once: the word is written as an element's name for a builtin that takes it so then
-- (true), or as an assignment to one ("="), which declare takes as it is also behind command, builtin or $c
-- (lib/fe_bash.lua)
local DECLARES = {declare = true, typeset = true, ["local"] = true, export = true, readonly = true}
local function keyfields(S, a, frags, element)
  local first = #a + 1
  R.fields(S, a, frags)
  local i = 1
  if element == "=" then
    if not S.shopt.array_expand_once or #a ~= first then return end
    while a[i] == "command" or a[i] == "builtin" or i > 1 and a[i] and match(a[i], "^%-[-p]p*$") do i = i + 1 end
    if DECLARES[a[i]] then
      a.literalKeys = a.literalKeys or {}
      a.literalKeys[first] = true
    end
    return
  end
  while a[i] == "command" and not S.zsh do i = i + 1 end
  if (a[i] == "unset" or element and S.shopt.array_expand_once) and #a >= first then
    a.literalKeys = a.literalKeys or {}
    for i = first, #a do a.literalKeys[i] = a[i] end
  end
end
-- a subscript's own error, told without the name of the command, and the end of the command line
local function badsubscript(S, aerr, text, why, token)
  S.errpfx = nil
  local _, e = pcall(aerr, S, text, why, token)
  e.top = true
  error(e, 0)
end
-- The key inside an indexed array's subscript in (( )) and [[ -v ]], v[m[$k]]: text, with the marks of what expansions
-- gave (whole: all of it is). Bash refuses one with a $, a backquote or an open double quote. (A backslash and quotes in
-- pairs it takes off, and then uses element 0 or refuses the ] after it: here they are the key's own.)
local function nested(S, text, marks, aerr, whole)
  local keys = {}
  for _, m in ipairs(whole and marks or R.bx.marks.inner(text, marks) or {}) do
    if m[3] == 2 then
      local part = sub(text, m[1], m[2])
      if whole then part = match(part, "%[.*") or "" end
      if find(part, "[$`]") then
        text = string.gsub(text, "[][]", "\\%0")
        badsubscript(S, aerr, text, "arithmetic syntax error: invalid arithmetic operator", match(text, "\\%[.*"))
      end
      keys[#keys + 1] = part
    end
  end
  local quotes = string.gsub(string.gsub(table.concat(keys), "\\.", ""), '"[^"]*"', "")
  if find(quotes, '"', 1, true) then badsubscript(S, aerr, text, "bad array subscript", match(text, "%S.*")) end
end

-- An indexed array's subscript in let, v[m["a\\b"]]: its quotes come off twice, first as between double quotes, then as
-- the key's own (bash). Here the first time, for text without expansions; \$ and \` stay, so that nothing more runs.
local function unquoted(ix)
  if find(ix, "[$`]") or not find(ix, '%[.*["\\]') then return ix end
  return (string.gsub(ix, '\\?["\\]', function(q)
    return q == '"' and "" or #q == 2 and sub(q, 2) or q
  end))
end

-- The key of an element that arithmetic names, l the name and its subscript as written, or one of two marks of no element,
-- told at each use: BADK, @ or * of an indexed array; BADN, let's m[it's], a quote or bracket left open.
-- write: "=" for a plain assignment, "+=" for one that reads the element first.
local function arithkeys(aerr, X, deref)
  local BADK, BADN = {}, {}
  -- (let under array_expand_once leaves the key of another array in the subscript as it stands, v[m[$k]]: bash has no
  -- element for it. A plain = goes on with its value; a value read without anything to expand is right as it is)
  local function unexpanded(S, ix, write)
    if write == "=" then return BADK end
    if write or find(ix, "[$`]") then
      local text = match(ix, "^[^]]*")
      badsubscript(S, aerr, text, "bad array subscript", text)
    end
  end
  local function key(S, l, write)
    if not l.ix then return end
    local v, ix = S.vars[deref(S, l.n)], l.ix
    local assoc = v and v.A
    if (ix == "@" or ix == "*") and not assoc then return BADK end
    if not S.inlet or l.marks then
      local text = not l.done and not l.marks and (S.adepth or 0) > (S.abase or 0)
      local marks = l.marks
      if not marks and not text and not l.done and not S.zsh then marks = false end
      return X.aindex(S, l.n, ix, nil, text, marks)
    end
    local let = S.inlet == "let"
    if S.shopt.array_expand_once then
      if let and not assoc and find(ix, "[", 1, true) then
        local none = unexpanded(S, ix, write)
        if none then return none end
      end
      -- (as it stands; but not in the text of a variable that let names, or that is named in a subscript)
      local here = (S.adepth or 0) == (S.abase or 0)
      if assoc and (here or S.inlet ~= "subscript") or let and here then return X.aindex(S, l.n, ix) end
    end
    if let and not l.done and find(ix, "[$`'\"\\[]") and not refname(l.n .. "[" .. ix .. "]") then return BADN end
    -- (an escaped double quote in the key inside an indexed array's subscript: refused when it has been taken off, bash)
    if (let or S.inlet == true and not S.zsh) and not assoc and not l.done then
      local open = find(ix, '%[[^]$`\']*\\"')
      ix = unquoted(ix)
      -- (\"one\": a pair of them quotes the key, once their backslashes are off)
      local quotes = open and string.gsub(string.gsub(ix, "\\.", ""), '[^"]', "")
      if open and (#quotes == 0 or #quotes % 2 == 1) then
        local text = string.gsub(ix, "\\(.)", "%1")
        badsubscript(S, aerr, text, "bad array subscript", text)
      end
    end
    return X.aindex(S, l.n, ix, nil, not l.done)
  end
  return key, BADK, BADN
end

return {
  arithkeys = arithkeys,
  nested = nested,
  assignel = assignel,
  target = target,
  refelem = refelem,
  valid = valid,
  fields = keyfields,
  waitname = waitname,
  waitset = waitset,
  close = close,
  refname = refname,
  expand = expand,
  emptykey = emptykey,
  elemkey = elemkey
}
