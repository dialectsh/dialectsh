-- SPDX-License-Identifier: MIT
-- pure/shline.lua: a line of dialectsh script that looks like a shell command (the run { } it wants), and the hint of
-- an unknown name that looks like an environment variable or a command; read by the compiler (lib/fe_dsh.lua). MIT
local sub, find, match = string.sub, string.find, string.match
local function set(s) local t = {} for w in s:gmatch("%S+") do t[w] = true end return t end
-- $HOME, $PATH: an upper-case name that is not declared is most likely the environment
local SHWORDS = set"ls echo cat grep cd rm mkdir cp mv find git make curl wc head tail sort touch chmod tar sed awk printf test"   -- commands written as code
-- more commands a line of shell starts with: with SHWORDS, a line "head -n 5 app.log" is told as a command (blind test 171)
local SHMORE = set("uniq cut tr du df jq xargs diff cmp tee nl paste comm basename dirname realpath readlink ln stat gzip gunzip zcat xz unzip zip sha256sum md5sum seq pwd " ..
  "rmdir rsync ssh scp wget python3 python node npm cargo docker kubectl tac rev fold column split csplit od xxd hexdump strings ps pgrep pkill du sqlite3 ip ping")
-- commands that act on the shell itself, which run { } refuses (E19): the hint names the dialectsh script way instead
local SELF = {cd = "a script does not change its working directory: give a command block its own, run { … }.cwd(dir), "
  .. "and join paths with File(dir) / name", pwd = "the working directory is File(\".\").absolute(), or run { pwd }.text()",
  shift = "the arguments are the list args: args.drop(1) is the rest"}
-- a line that looks like a shell command (a command's name, then a word, an option or a path): the run { } it wants, else nil
local function SHLINE(src, at)
  local w, rest = match(src, "^([%a_][%w_]*)[ \t]+([^\n]*)", at)
  if not w then w, rest = match(src, "^([%a_][%w_]*)[ \t]*\n", at) or match(src, "^([%a_][%w_]*)[ \t]*$", at), "" end
  if not w or not (SHWORDS[w] or SHMORE[w]) then return end
  if SELF[w] then return SELF[w] end
  if rest ~= "" and not match(rest, "^[%-+%w_%./~\"'$*]") then return end
  if match(rest, "^[%w_]+%s*[=(]") or match(rest, "^in%s") then return end
  for _, d in ipairs{"val%s+" .. w .. "[^%w_]", "var%s+" .. w .. "[^%w_]", "fun%s+" .. w .. "[^%w_]",
      "for%s*%(%s*" .. w .. "[^%w_]", "{%s*" .. w .. "%s*%->"} do
    if find(src, d) then return end end
  local line = (w .. (rest ~= "" and " " .. rest or "")):gsub("%s+$", "")
  if #line > 60 then line = (match(sub(line, 1, 58), "^(.*%S)%s") or sub(line, 1, 57)) .. " …" end
  return "this looks like a shell command; write run { " .. line .. " }" end
local function ENVLIKE(n) return match(n, "^%u[%u%d_]+$") and "; the environment is env." .. n .. " (in a command ${env." .. n .. "})"
  or SELF[n] and "; " .. SELF[n] or SHWORDS[n] and "; a command in dialectsh script is run { " .. n .. " … }" or "" end
return {words = SHWORDS, line = SHLINE, envlike = ENVLIKE}
