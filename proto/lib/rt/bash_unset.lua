-- SPDX-License-Identifier: MIT
-- rt/bash_unset.lua: unset.
local R, vp = R, vp
local X = R.need("bash")
local BB = X.BB
local sub, find, match = string.sub, string.find, string.match
local say, isname = X.say, X.isname
local Options = R.need("bash_options")
local pf = Options.pf
local setopt = Options.setopt
local function curframe(S)
  return S.frames[#S.frames]
end
-- the call stack's own arrays: bash refuses to unset them
local NOUNSET = {BASH_SOURCE = true, BASH_LINENO = true, BASH_ARGV = true, BASH_ARGC = true}
BB.unset = function(S, a)
  local i, mode = 2, nil
  local seen = {}
  while a[i] and match(a[i], "^%-.") and a[i] ~= "--" do
    for c in sub(a[i], 2):gmatch(".") do
      if c == "f" then
        mode = "f"
      elseif c == "v" then
        mode = "v"
      elseif c == "n" then
        mode = "n"
      else
        say(S, "unset: -" .. c .. ": invalid option")
        vp.write(2, "unset: usage: unset [-f] [-v] [-n] [name ...]\n")
        return pf(S, 2)
      end
      seen[c] = true
    end
    i = i + 1
  end
  if seen.f and seen.v then
    say(S, "unset: cannot simultaneously unset a function and a variable")
    return 1
  end
  -- (-f with -n, in either order: the function; -n with -v: the reference itself)
  if seen.f then
    mode = "f"
  elseif seen.n and mode == "v" then
    mode = "n"
  end
  if a[i] == "--" then
    i = i + 1
  end
  local st = 0
  -- (unsetting POSIXLY_CORRECT ends posix mode)
  if mode ~= "f" and S.opts.posix then
    for j = i, #a do
      if a[j] == "POSIXLY_CORRECT" then
        local r = S.vars.POSIXLY_CORRECT
        if not (r and r.ro) then
          setopt(S, "posix", false)
          S.opts.posix = nil
        end
      end
    end
  end
  for j = i, #a do
    local n = a[j]
    if mode == "f" then
      if S.funcs[n] and S.fro and S.fro[n] then
        say(S, "unset: " .. n .. ": cannot unset: readonly function")
        st = 1
      else
        S.funcs[n] = nil
        if S.ftrace then
          S.ftrace[n] = nil
        end
        if S.fexp then
          S.fexp[n] = nil
        end
      end
    else
      -- (this name's: see below)
      local mode = mode
      local viaElement
      -- (unset -n of an element or of what is no name: nothing, and no error, bash)
      if mode == "n" and not S.zsh and not isname(n) then goto nextname end
      if mode ~= "n" and isname(n) then
        local d, dix = X.deref(S, n)
        -- (through a reference: a variable only, not a function of its target's name, bash)
        if d ~= n and mode == nil then
          mode = "v"
        end
        if dix then
          viaElement = true
          n = d .. "[" .. dix .. "]"
        elseif d ~= "\0" then
          n = d
        end
      end
      local nn, ix = match(n, "^([%a_][%w_]*)%[(.*)%]$")
      -- (text that names no element, a key with an open quote, m[it's]: no name at all, bash; a reference's
      -- element under array_expand_once is found already)
      local found = viaElement and S.shopt.array_expand_once
      -- (nor does unset v[m[$k]], v indexed, with a quote or a bracket too many in the key)
      local word = a.literalKeys and a.literalKeys[j] == n
      if nn and not S.zsh and not found then
        local r = S.vars[X.deref(S, nn)]
        if not word and not X.lvname(S, n) or word and r and not r.A and not X.refname(n) then
          nn = nil
        end
      end
      local _, rix
      if nn then
        _, rix = X.deref(S, nn)
      end
      if nn and rix then
        -- (a reference to an element, subscripted: bash unsets nothing)
      elseif nn then
        nn = X.deref(S, nn)
        local r = S.vars[nn]
        local ix0 = ix
        local literal = r and r.A and (S.zsh or S.shopt.array_expand_once or word)
        -- (unset v[$k]: evaluated as it is, bash)
        local nested = find(ix, "^[%a_][%w_]*%[")
        if r and not literal and ix ~= "@" and ix ~= "*" and (find(ix, "[$`'\"\\]") or r.A and sub(ix, 1, 1) == "~") then
          -- (array_expand_once: an indexed one's is evaluated as it is, but for the key of an element in it)
          if r.A or nested or not word and not S.shopt.array_expand_once then ix = X.aindex(S, nn, ix, true, true) end
        end
        if X.isro(S, nn) then
          say(S, "unset: " .. nn .. ": cannot unset: readonly variable")
          st = pf(S, 1)
        elseif NOUNSET[nn] and not r then
          say(S, "unset: " .. nn .. ": cannot unset")
          st = pf(S, 1)
        elseif r then
          if (ix == "@" or ix == "*") and not r.A then
            -- an indexed array is emptied (an associative one has such keys)
            if r.a then
              r.a = {}
            elseif not viaElement then
              say(S, "unset: " .. nn .. ": not an array variable")
              st = 1
            end
            -- (an associative array's key that expands to nothing is a bad subscript; one written empty is no key)
          elseif r.A and ix == "" and ix0 ~= "" then
            say(S, "unset: [" .. ix0 .. "]: bad array subscript")
            st = 1
          elseif r.A then
            X.aput(r.A, ix, nil)
            X.adel(r, ix)
            -- (an indexed array's empty subscript names no element: nothing goes, bash)
          elseif r.a and ix == "" then
          elseif r.a then
            local x = X.subint(S, ix)
            if x < 0 then
              local k = X.akeys(r.a)
              x = (k[#k] or -1) + 1 + x
            end
            if x < 0 then
              say(S, "unset: [" .. ix .. "]: bad array subscript")
              st = 1
            else
              X.aput(r.a, x, nil)
            end
          elseif (X.subint(S, ix)) == 0 then
            BB.unset(S, {"unset", "-v", nn})
          elseif not viaElement then
            -- Only a direct subscript diagnoses a missing scalar element.
            say(S, "unset: " .. nn .. ": not an array variable")
            st = 1
          end
        end
      elseif not isname(n) and mode == nil then
        if S.funcs[n] and S.fro and S.fro[n] then
          say(S, "unset: " .. n .. ": cannot unset: readonly function")
          st = 1
        else
          S.funcs[n] = nil
          if S.fexp then
            S.fexp[n] = nil
          end
        end
      elseif not isname(n) then
        say(S, "unset: `" .. n .. "': not a valid identifier")
        st = pf(S, 1)
      elseif mode ~= "f" and not S.vars[n] and (S.rodyn or X.RODYN)[n] then
        say(S, "unset: " .. n .. ": cannot unset: readonly variable")
        st = pf(S, 1)
      elseif mode ~= "f" and NOUNSET[n] and not S.vars[n] then
        say(S, "unset: " .. n .. ": cannot unset")
        st = pf(S, 1)
      else
        local r = S.vars[n]
        -- (PIPESTATUS stays what it is, bash)
        if mode ~= "n" and not (r and r.ro) and n ~= "PIPESTATUS" then
          X.undyn(S, n)
        end
        -- (GLOBIGNORE unset, also one never set: dotglob is off, bash)
        if n == "GLOBIGNORE" and mode ~= "n" and not (r and r.ro) then
          S.shopt.dotglob = false
        end
        -- unset -n: only a name reference (a readonly variable is still refused, bash)
        if mode == "n" and r and not r.n and not r.ro then
          r = nil
        end
        if r and r.ro then
          say(S, "unset: " .. n .. ": cannot unset: readonly variable")
          st = pf(S, 1)
        elseif r then
          -- a local of the current function stays local (and unset)
          -- a local of a calling function is removed: the variable it shadowed shows again
          local fr = curframe(S)
          -- (as an assignment to it: the table is emptied)
          if n == "PATH" then
            S.hashed = nil
          end
          if n == "GLOBIGNORE" then
            S.shopt.dotglob = false
          end
          if n == "BASH_XTRACEFD" then
            X.xtfd(S, nil)
          end
          if r.tmp then
            local sv = r.tmp.sv
            S.vars[n] = sv[n] or nil
            sv[n] = nil
          elseif fr and fr[n] ~= nil then
            S.vars[n] = {decl = true, x = r.fromtemp and r.x}
          else
            local up
            for k = #S.frames - 1, 1, -1 do
              if S.frames[k][n] ~= nil then
                up = S.frames[k]
                break
              end
            end
            if up and S.shopt.localvar_unset then
              S.vars[n] = {decl = true}
            elseif up then
              S.vars[n] = up[n] or nil
              up[n] = nil
            else
              S.vars[n] = nil
            end
          end
        elseif mode == nil and S.funcs[n] then
          if S.fro and S.fro[n] then
            say(S, "unset: " .. n .. ": cannot unset: readonly function")
            st = 1
          else
            S.funcs[n] = nil
            if S.fexp then
              S.fexp[n] = nil
            end
          end
        end
      end
    end
    ::nextname::
  end
  return st
end
