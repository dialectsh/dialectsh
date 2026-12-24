-- SPDX-License-Identifier: MIT
-- Bash changes these categories on assignment. Probe availability without
-- changing the process locale shared by all strands.
local categories = {
  LC_ALL = true, LC_CTYPE = true, LC_COLLATE = true, LC_MESSAGES = true,
  LC_TIME = true, LC_NUMERIC = true, LANG = true
}
local function changed(S, name, startup)
  if S.zsh or not vp.codeset then return end
  local all = R.get(S, "LC_ALL") or ""
  if all ~= "" and name ~= "LC_ALL" then return end
  local value = R.get(S, name) or ""
  if name ~= "LANG" and value ~= "" and not vp.codeset(value) then
    local msg = "warning: setlocale: " .. name .. ": cannot change locale (" .. value .. "): No such file or directory"
    if startup then
      vp.write(2, (S.arg0 or "bash") .. ": " .. msg .. "\n")
    else
      R.bx.say(S, msg)
    end
  end
  if startup or name == "LANG" or name == "LC_CTYPE" or name == "LC_ALL" then
    if startup then S.lastmb = false end
    R.bx.ismb(S)
  end
end
-- characters are UTF-8 sequences when the script's locale (LC_ALL, LC_CTYPE, LANG) is a UTF-8 one, else bytes, as in
-- bash (none set: C); a string that is not valid UTF-8 counts bytes either way
local function isutf8(name)
  return name:lower():find("utf%-?8") ~= nil
end
local function env(name)
  local v = os.getenv(name)
  return v ~= "" and v or nil
end
-- (none set: the locale the shell started with, as bash goes back to it)
local atstart = isutf8(env("LC_ALL") or env("LC_CTYPE") or env("LANG") or "")
-- (a locale named: what the system says its character set is (hi_IN is UTF-8, en_US is not); one not installed leaves
-- the locale as it was, as bash's setlocale failing does: "none", and the last answer stands)
local classes = {}
local function class(name)
  local c = classes[name]
  if c ~= nil then return c end
  if vp.codeset then
    local cs = vp.codeset(name)
    if cs == nil then c = "none" else c = cs:upper() == "UTF-8" end
  else
    c = isutf8(name)
  end
  classes[name] = c
  return c
end
-- the answer for the locale NAME (nil: none set), and whether NAME itself gave it
local function answer(S, name)
  if name == nil then return atstart, false end
  local c = class(name)
  if c ~= "none" then return c, true end
  if S.lastmb == nil then return atstart, false end
  return S.lastmb, false
end
-- adds to X (rt/bash) what asks for the kind of characters; returns X.mb
local function characters(X)
  local function mb(S, localeonly)
    if S.dialect == "sh" and S.opts.utf8 ~= nil then return S.opts.utf8 end
    local n = X.ctypename(S, localeonly)
    -- sh honors an explicit codeset even when the host does not install that locale.
    if S.dialect == "sh" then
      if not n then return false end
      local encoding = n:match("%.([^@]+)")
      if encoding then return encoding:lower():match("^utf%-?8$") ~= nil end
    end
    local c, named = answer(S, n)
    if named then S.lastmb = c end
    return c
  end
  X.mb = mb
  X.ismb = mb
  -- ($'...' is decoded as it is read, in the locale of the moment: the parser asks; a text compiled and kept is
  -- kept apart per kind of locale when it may hold \u or \U, X.lockey)
  function X.lockey(S, src)
    if src:find("\\[uU]") and not mb(S) then return "\0c" end
    return ""
  end
  -- (without keeping it as the last answer: the compile cache's stamp looks, it does not set)
  function X.nombnow()
    local S = R.cur
    return S and S.bash and not answer(S, X.ctypename(S))
  end
  -- X.ccnomb: the answer a cached unit was parsed with, while it is parsed again (rt/ccache)
  local function parsernomb()
    if X.ccnomb ~= nil then return X.ccnomb end
    local S = R.cur
    return S and S.bash and not mb(S)
  end
  -- (the parser is loaded by what needs it: most strands do not, and it is a fifth of what one holds)
  R.whenfrontend("bash", function(F)
    F.setnomb(parsernomb)
  end)
  return mb
end
return {categories = categories, changed = changed, characters = characters}
