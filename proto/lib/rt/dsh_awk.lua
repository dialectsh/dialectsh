-- SPDX-License-Identifier: MIT
-- runtime of dsh `awk { }` blocks: builds the command `awk -- program files…` with variables in the environment. MIT
local M = {}
-- the names a map may not give: awk's keywords and functions, its arrays (as lib/dsh/awk.lua notvar, which refuses
-- them by name when compiled)
local WORD = {}
for w in ("BEGIN END BEGINFILE ENDFILE if else while for do in break continue next nextfile exit return delete function func getline print printf length substr index split sub gsub match sprintf tolower toupper int sqrt exp log sin cos atan2 rand srand system close fflush and or xor compl lshift rshift mktime strftime strtonum systime"):gmatch("%S+") do
  WORD[w] = true
end
local function NOTVAR(n)
  if WORD[n] then return n .. " is awk's own word; give the value another name" end
  if n == "ARGV" or n == "ENVIRON" then return n .. " is an array of awk's own; give the value another name" end end
function M.new(d, E, DM, S)
  local sh = E.sh
  local o = {}
  function o.cmd(line, text, ...)
    local items, vars, n = {}, {}, select("#", ...)
    -- the values go in the environment (ENVIRON keeps them as awk reads input: no escapes, numbers compare as numbers),
    -- under AWKVAR_, not DSH_: DSH_ names configure dialectsh, and a child of our own binary under a policy or
    -- --untrusted never gets them from its parent (core/vp.c childenv); these are data for the program only
    for i = 1, n do local x = select(i, ...)
      if DM.ismap(x) then
        for _, k in ipairs(x.k) do
          if type(k) ~= "string" or not k:find("^[%a_][%w_]*$") then DM.failat(line, "awk: variable names are words, not " .. DM.str(k)) end
          local why = NOTVAR(k) if why then DM.failat(line, "awk: " .. why) end
          local v = x.v[k]
          if (type(v) == "table" and not DM.israt(v)) or v == nil then
            DM.failat(line, "awk: " .. k .. " is " .. DM.kind(v) .. "; a variable holds a string, a number or a Boolean")
          end
          items[#items + 1] = sh.env("AWKVAR_" .. k, DM.awktext(v)) vars[#vars + 1] = k .. " = ENVIRON[\"AWKVAR_" .. k .. "\"]" end
      else local a = d.arg(x) if type(a) == "table" then for _, f in ipairs(a) do items[#items + 1] = f end else items[#items + 1] = a end end end
    -- line 1 sets the variables; the program starts on its own dsh line
    local prog = (#vars > 0 and "BEGIN { " .. table.concat(vars, "; ") .. " }" or "") .. string.rep("\n", line - 1) .. text
    local files = {} for _, it in ipairs(items) do if type(it) == "string" then files[#files + 1] = it end end
    -- awk(text) { }: an argument is a file to read; text with a line end is meant as the input
    for _, f in ipairs(files) do
      if f:find("\n", 1, true) then
        DM.failat(line, "awk: an argument of awk(…) is a file to read, and this one holds a line end; to give text as "
          .. "the input write awk { … }.input(text)")
      end
    end
    local args = {}
    for _, it in ipairs(items) do if type(it) ~= "string" then args[#args + 1] = it end end
    args[#args + 1] = "awk" args[#args + 1] = "--" args[#args + 1] = prog
    -- a file named min=0 is a file: awk would read an operand name=value as an assignment
    for _, f in ipairs(files) do args[#args + 1] = f:find("^[%a_][%w_]*=") and "./" .. f or f end
    return sh.cmd(table.unpack(args)) end
  return o end
return M
