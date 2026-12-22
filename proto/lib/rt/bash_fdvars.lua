-- SPDX-License-Identifier: MIT
local match, tointeger = string.match, math.tointeger
return function(X)
  local scalar, abort, deref, say = X.scalar, X.abort, X.deref, X.say
  -- {name}> redirections: a free descriptor from 10, its number assigned to name
  -- the value of {var} or {arr[sub]}
  function X.fdvar(S, n)
    local b, sb = match(n, "^([%a_][%w_]*)%[(.*)%]$")
    if b then return X.elem(S, b, X.aindex(S, b, sb, nil, true)) end
    return scalar(S, n)
  end
  local function fdvars0(S, rd)
    local any
    for i = 1, #rd do local f = rd[i][1] if type(f) == "string" or rd[i][2] == ">&>" or rd[i][2] == ">&?" then any = true break end end
    if not any then return rd end
    local o, taken = {pipein = rd.pipein, pipeout = rd.pipeout}, nil
    for i = 1, #rd do
      local r = rd[i]
      if r[2] == ">&?" then
        -- (expanded in turn, see redir1)
        local t, e = r[3] if type(t) == "function" then o[#o + 1] = {1, ">&?", t, r[4]} goto nx end
        -- refused: redir1 reports it
        if t == nil then o[#o + 1] = {1, ">", function() return nil, e end}
        -- (a number, blanks around it allowed; none: a bad descriptor)
        elseif match(t, "^%s*%d+%s*$") or match(t, "^%d+%-$") or t == "-" or t == "" then o[#o + 1] = {1, ">&", t, r[4]}
        else o[#o + 1] = {1, ">", t} o[#o + 1] = {2, ">&", "1"} end
      elseif r[2] == ">&>" then
        o[#o + 1] = {1, ">", r[3]} o[#o + 1] = {2, ">&", "1"}
      elseif type(r[1]) == "string" then
        local n = match(r[1], "^{(.*)}$")
        -- (its word is expanded in its turn, after the redirections before it: a {var} one of them set too, bash; an
        -- ambiguous one is told by the variable's name)
        local t = r[3] if type(t) == "function" then
          local f = t
          t = function(S1)
            local v, m = f(S1)
            if v == nil and m and match(m, ": ambiguous redirect$") then m = n .. ": ambiguous redirect" end
            return v, m
          end
        end
        -- its descriptor in its turn too (redir1 asks once the word is expanded): a close takes the one the variable holds
        -- then; else one free then, not given to an earlier {var} or named by a redirection of this command (bash)
        local alloc
        local function fdof(S1, tv, r1)
          if S1.zsh and X.isro(S1, n) then return nil, n .. ": read-only variable" end
          if (r[2] == ">&" or r[2] == "<&") and tv == "-" then
            local fd = tointeger(tonumber(match(X.fdvar(S1, n) or "", "^%s*%+?(%d+)%s*$") or ""))
            if not fd then return nil, n .. ": ambiguous redirect" end
            return fd
          end
          if S1.zsh and S1.opts.noclobber then
            local old = tointeger(tonumber(X.fdvar(S1, n) or ""))
            if old and old >= 0 and old < 512 and vp.dup2(old, old) then
              return nil, "can't clobber parameter " .. n .. " containing file descriptor " .. old
            end
          end
          if not taken then taken = {} for _, x in ipairs(rd) do if type(x[1]) == "number" then taken[x[1]] = true end end end
          local fd
          for k = 10, 500 do if not taken[k] and not vp.dup2(k, k) then fd = k break end end
          if not fd then abort(S1, "cannot allocate a descriptor", 1) end
          taken[fd] = true alloc = fd r1.keep = true
          return fd
        end
        do
          local function after()
            if not alloc then return end
            local fd = alloc
            local b, sb = match(n, "^([%a_][%w_]*)%[(.*)%]$")
            local l = S.fdvtmp
            if l then local c = S.vars[b or n] local cp if c then cp = X.reccopy(c) end
              l[#l + 1] = {fd = fd, n = b or n, c = c, cp = cp} end
            -- (a variable it cannot be assigned to: the descriptor is closed again and the redirection fails, bash)
            -- (an associative array's key that expands to nothing is a bad subscript, bash)
            local ok, e = pcall(function() if b then local ix = X.aindex(S, b, sb, nil, true)
              if ix == "" and sb ~= "" and S.vars[deref(S, b)] and S.vars[deref(S, b)].A then say(S, n .. ": bad array subscript") error({k = "abort", n = 1}, 0) end
              X.assign(S, b, ix, false, tostring(fd)) else X.assign(S, n, nil, false, tostring(fd)) end end)
            if not ok then
              if type(e) == "table" and e.k == "abort" then vp.close(fd) if l then l[#l] = nil end return false, n .. ": cannot assign fd to variable" end
              error(e, 0)
            end
            S.keepfd = S.keepfd or {} S.keepfd[fd] = true
          end
          o[#o + 1] = {fdof, r[2], t, r[4], after = after, vn = n}
        end
      else o[#o + 1] = r end
      ::nx::
    end
    return o
  end
  local function fdvars(S, rd)
    local ok, r = pcall(fdvars0, S, rd)
    if not ok then if type(r) == "table" then r.inrd = true end error(r, 0) end
    return r
  end
  X.fdvars = fdvars
  return fdvars
end
