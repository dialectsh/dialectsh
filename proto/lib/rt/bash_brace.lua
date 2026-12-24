-- SPDX-License-Identifier: MIT
-- rt/bash_brace.lua: what the loops of a brace expansion need when they run (lib/bash/brace.lua, lib/fe_bash.lua)
local R, vp = R, vp
local find, sub, byte = string.find, string.sub, string.byte

return function(X)
  -- Too many words for one command: the script ends there, whatever set -e says. A command left out while the rest
  -- goes on would be worse. (X.bracecheck finds most of these before the first command runs.)
  local function toomany(n)
    return "brace expansion: " .. n .. " words, too many (at most 100000000 words for a command): write a loop"
  end
  function X.bracemax(S, n)
    X.say(S, toomany(n))
    error({k = "exit", n = S.zsh and 1 or 2, err = true}, 0)
  end

  -- a number with zeros in front, w characters wide, its minus sign one of them
  local function pad(i, w)
    local s = tostring(i)
    local sign = i < 0 and "-" or ""
    if sign ~= "" then s = sub(s, 2) end
    return sign .. ("0"):rep(w - #sign - #s) .. s
  end
  X.bracepad = pad

  -- the words of for i in {from..to..step} as a list that makes each one when it is asked for
  function X.bracecount(from, to, step, width, word)
    local distance = from <= to and to - from or from - to
    -- (one more than the steps, but not more than an integer holds: no loop counts that far)
    local n = distance // (step < 0 and -step or step)
    if n < math.maxinteger then n = n + 1 end
    return setmetatable({}, {
      __len = function() return n end,
      __index = function(_, k)
        if math.type(k) ~= "integer" or k < 1 or k > n then return nil end
        local i = from + (k - 1) * step
        return word(width and pad(i, width) or i)
      end
    })
  end

  -- Could the text at byte p of src, up to the blanks around it, make too many words? A rough and quick guess: the
  -- compiler counts exactly.
  local function many(src, p)
    local a, b = p, p
    while a > 1 and p - a < 1000 and byte(src, a - 1) > 32 do a = a - 1 end
    while b < #src and b - p < 1000 and byte(src, b + 1) > 32 do b = b + 1 end
    local words, lists = 1.0, 1.0
    for body in sub(src, a, b):gmatch("{([^{}]*)") do
      local x, y = body:match("^([%-%+]?%d+)%.%.([%-%+]?%d+)")
      if x then words = words * (math.abs(tonumber(x) + 0.0 - tonumber(y)) + 1)
      elseif find(body, "^.%.%.") then words = words * 64
      else
        local _, commas = body:gsub(",", "")
        words, lists = words * (commas + 1), lists * (commas + 1)
      end
    end
    return words > 1e7 or lists > 1e4, b
  end
  local function suspicious(src)
    for _, mark in ipairs({"..", "}{"}) do
      local p = find(src, mark, 1, true)
      while p do
        local yes, last = false, p + 1
        if mark == "}{" or find(src, "^[%w%-%+]", p + 2) and find(src, "^%w", p - 1) then yes, last = many(src, p) end
        if yes then return true end
        p = find(src, mark, last + 1, true)
      end
    end
  end
  -- A script with a command whose brace expansion makes too many words stops before its first command.
  function X.bracecheck(S, fe, src, opts, name)
    if S.inter or not suspicious(src) or find(src, "braceexpand", 1, true) or find(src, "set +B", 1, true) then return end
    if S.zsh and find(src:lower():gsub("_", ""), "ignorebraces", 1, true) then return end
    local line, n = fe.bracerefused(src, opts)
    if not line then return end
    vp.write(2, (name or S.arg0) .. (S.zsh and ":" or ": line ") .. line .. ": " .. toomany(n) .. "\n")
    R.throw("exit", S.zsh and 1 or 2)
  end
end
