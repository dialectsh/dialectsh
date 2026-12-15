-- SPDX-License-Identifier: MIT
-- Originally written by Jan Kotek for Appubox.
-- clilib.locale: one Lua locale rule, shared by the tools that read the locale. Text as it came from localeenv.lua:
-- localeenv: what glibc's setlocale(CATEGORY, "") makes of LANG, LC_ALL and LC_* on a system whose only locales are C,
-- C.UTF-8 and POSIX: a minimal Debian 13 (libc-bin's C.utf8, no locales package). That is all the core has (English is
-- hardcoded, another language is a patch and a rebuild; there is no runtime locale data). Shared by `locale` and the tools that pick a charset from the environment.
--   M.CATS                 the twelve categories, in glibc's category order (LC_CTYPE = 0 ... LC_IDENTIFICATION = 12)
--   M.name(cat)            the name setlocale(cat, "") looks up: LC_ALL, else cat, else LANG (empty = unset), else "C"
--   M.find(name)           "C" | "C.UTF-8", or nil and strerror's text (missing: ENOENT, malformed: EINVAL)
--   M.set(cat)             M.find(M.name(cat))
--   M.set_all()            setlocale(LC_ALL, ""): a table cat -> kind, or nil and the error of the first category that
--                          fails (glibc loads them from LC_IDENTIFICATION down; one failure changes nothing)
--   M.codeset()            nl_langinfo(CODESET) after a program's setlocale(LC_ALL, ""): "UTF-8" or "ANSI_X3.4-1968"
local M = {}
M.CATS = { "LC_CTYPE", "LC_NUMERIC", "LC_TIME", "LC_COLLATE", "LC_MONETARY", "LC_MESSAGES", "LC_PAPER", "LC_NAME",
  "LC_ADDRESS", "LC_TELEPHONE", "LC_MEASUREMENT", "LC_IDENTIFICATION" }
M.ENOENT, M.EINVAL = "No such file or directory", "Invalid argument"

local function env(n) local v = os.getenv(n); if v == "" then return nil end return v end
function M.name(cat) return env("LC_ALL") or env(cat) or env("LANG") or "C" end

-- what setlocale makes of NAME on a minimal Debian 13: "C" (C, POSIX), "C.UTF-8" (language C with a UTF-8 codeset,
-- e.g. C.utf8, C_US.UTF-8@x, /C.utf8), or nil and ENOENT (no such locale) / EINVAL (a malformed name, see below)
function M.find(name)
  if name == "C" or name == "POSIX" then return "C" end
  -- refused before any lookup: too long, a ".." path step, or a "/" in a name that is not an absolute path
  if #name > 255 or name == ".." or name:find("/../", 1, true) or name:sub(1, 3) == "../" or name:sub(-3) == "/.."
    or (name:find("/", 1, true) and name:byte(1) ~= 47) then return nil, M.EINVAL end
  -- LANGUAGE[_TERRITORY][.CODESET][@MODIFIER], leading slashes skipped
  local rest = name:match("^/*(.*)$")
  local lang
  lang, rest = rest:match("^([^_.@]*)(.*)$")
  if lang ~= "C" then return nil, M.ENOENT end
  rest = rest:gsub("^_[^.@]*", "")
  local cs = rest:match("^%.([^@]*)")
  if cs then
    cs = cs:gsub("[^A-Za-z0-9_.,:%-]", ""):lower()
    if cs == "utf-8" or cs == "utf8" then return "C.UTF-8" end
  end
  return nil, M.ENOENT
end
function M.set(cat) return M.find(M.name(cat)) end
function M.set_all()
  local t = {}
  for i = #M.CATS, 1, -1 do
    local k, e = M.set(M.CATS[i])
    if not k then return nil, e end
    t[M.CATS[i]] = k
  end
  return t
end
function M.codeset()
  local t = M.set_all()
  return t and t.LC_CTYPE == "C.UTF-8" and "UTF-8" or "ANSI_X3.4-1968"
end
return M
