-- SPDX-License-Identifier: MIT
-- rt/bash_simple.lua - a bash simple command (X.simple): its bookkeeping around R.simple ($_, PIPESTATUS, pending
-- jumps, process substitutions), and the short cut for a builtin or function without assignments or redirections.
-- Loaded by rt/bash.lua with the helpers it keeps local.
local R, vp = R, vp
local pcall, error, type = pcall, error, type
local find, match, format, concat = string.find, string.match, string.format, table.concat
local hooks = R.need("policy").hooks
return function(X, H)
  local forks, rdcontained, fdvars, psubclose, hasfv = H.forks, H.rdcontained, H.fdvars, H.psubclose, X.hasfv
  local say, BB, B = X.say, X.BB, R.builtin
  -- (a declaration's array value: its name, bash)
  local function lastword(argv)
    local last = argv[#argv]
    if last and find(last, "\0", 1, true) then last = match(last, "^([%a_][%w_]*)%+?=%zarr%d+$") or last end
    return last
  end
  -- what follows R.simple in a simple command: ok and e as its pcall gave them; true and its status, or false and
  -- the error
  local function after(S, ok, e, my, last)
    -- (a substitution's status is the command's only when nothing ran: not the next empty command's)
    S.oneshot = nil S.csubst = nil
    S.darr = nil
    if ok and S.pendjump then
      local j = S.pendjump
      S.pendjump = nil
      return false, j
    end
    if not ok then S.pendjump = nil end
    -- (its status, even when it ran pipelines of its own: eval, a function; set -e ending the shell on it too)
    if ok or not (type(e) == "table" and e.k == "exit") or e.ee and S.st == e.n then S.pipestatus = nil end
    -- (break and continue have completed too: their last word is _, bash)
    if not ok and type(e) == "table" and (e.k == "break" or e.k == "cont") and S.errfor ~= my then
      S.lastarg = last S.pendlast = nil
    end
    if not ok then return false, e end
    -- (_ given attributes or made local: the next command's last word replaces it, as $_)
    -- (a command has completed: exec passes no inherited _ from now on)
    if S.errfor ~= my then S.lastarg = last end
    S.pendlast = nil S.inhunder = nil S.vars._ = nil
    return true, e
  end
  -- _ takes the last argument once the command has completed: R.status sets it before an ERR trap runs (whose
  -- commands then leave theirs), a function's at its return; else here after the command
  local function pend(S, isfn, last)
    local my = (S.cmdn or 0) + 1
    S.cmdn = my
    if isfn then S.callid = my else S.pendlast, S.pendarg = my, last end
    return my
  end
  -- a simple command: true and its status, or false and the error it raised
  local function run1(S, argv, assigns, rd, line, neg)
    local one = S.oneshot S.oneshot = nil -- for R.exec only: not for what expanding this command runs
    local fvtemp
    if rd then
      -- (with no words, a {var} redirection leaves status 0, not a substitution's: fdv, bash)
      local fv if #argv == 0 then for i = 1, #rd do if type(rd[i][1]) == "string" then fv = true end end end
      if hasfv(rd) then
        if #argv == 0 or forks(S, argv, true) then fvtemp = 1
        elseif S.shopt.varredir_close and argv[1] ~= "exec" then fvtemp = 2 end
      end
      rd = fdvars(S, rd) -- ({var} descriptors in their turn: see X.with1)
      if fv then rd = table.move(rd, 1, #rd, 1, {}) rd.fdv = true end
    end
    local last = lastword(argv)
    if X.tracef then
      X.tracef:write(format("%s %d %d %s %s\n", tostring(S.pid), S.line or 0, S.depth,
        (S.srcfile or S.mainsrc or "?"):match("[^/]*$"), concat(argv, " "):sub(1, 200)))
      X.tracef:flush()
    end
    local my = pend(S, S.funcs[argv[1]], last)
    if assigns then
      local bad for i = 1, #assigns do if assigns[i][3] then bad = true break end end
      if bad then
        local o = {}
        for i = 1, #assigns do
          local a = assigns[i]
          if a[3] then say(S, "`" .. a[3] .. "': not a valid identifier") else o[#o + 1] = a end
        end
        assigns = #o > 0 and o or nil
      end
    end
    S.oneshot = one
    if S.darr and S.funcs[argv[1]] then -- (a function of a declaration builtin's name: an array value's operand is its name)
      argv = table.move(argv, 1, #argv, 1, {})
      for i = 2, #argv do argv[i] = match(argv[i], "^([%a_][%w_]*)%+?=%zarr%d+$") or argv[i] end
    end
    local ok, e
    if fvtemp then ok, e = pcall(X.fdvtemp, S, fvtemp == 2, R.simple, S, argv, assigns, rd, line, neg)
    else ok, e = pcall(R.simple, S, argv, assigns, rd, line, neg) end
    return after(S, ok, e, my, last)
  end
  -- the tail of X.simple: L the command level before it
  local function done(S, argv, rd, L, bang0, ok, e)
    S.clev = L
    -- (a command bash forks for makes its redirections in that child: a process substitution there is no $!)
    if rd and S.bang ~= bang0 and (#argv == 0 or forks(S, argv, true)) then S.bang = bang0 end
    if S.psubs then psubclose(S, L) end
    if not ok and rdcontained(e) and (#argv == 0 or forks(S, argv, true)) then
      S.xtdone = nil
      return R.status(S, #argv > 0 and e.fatal and e.n or 1)
    end
    if not ok then error(e, 0) end
    return e
  end
  -- The short cut: R.simple's own for a bash builtin or function (rt/exec.lua), taken where run1 has nothing of its
  -- own to do (no trace file, declaration, one-shot launch, background input). A command that succeeds needs no
  -- pcall of its own; one that fails, or may raise in R.status (a nonzero status, a trap or signal pending, !), takes
  -- the same steps under a pcall.
  local invoke = R.invoke
  local function simpledone(S, st, neg, sig)
    S.st = st
    if neg then
      S.pipestatus = {st}
      S.st = st == 0 and 1 or 0
    end
    if sig ~= 0 then __onsignal(sig) end
    R.checksig(S)
    return R.status(S, st)
  end
  local function fast(S, argv, line, neg, fn, kind, impl)
    local L = S.clev or 0
    S.clev = L + 1
    local last = lastword(argv)
    local my = pend(S, fn, last)
    S.line = line
    S.csubst = nil
    local ok, st = invoke(S, argv, kind, impl)
    if ok then st = st or 0 end
    -- (vp.pending takes the signal it tells of: simpledone acts on it)
    local sig, quick = 0, false
    if ok and st == 0 and not neg and not S.trapq and not S.pendjump then
      sig = vp.pending()
      quick = sig == 0
    end
    if quick then
      -- R.status(S, 0) for bash, then what after and done do for a command that succeeded
      S.st = 0
      S.nost = nil
      if S.pendlast then S.lastarg = S.pendarg end
      S.noerrst = nil
      S.psfresh = nil
      S.oneshot = nil S.csubst = nil S.darr = nil
      S.pipestatus = nil
      if S.errfor ~= my then S.lastarg = last end
      S.pendlast = nil S.inhunder = nil S.vars._ = nil
      S.clev = L
      if S.psubs then psubclose(S, L) end
      return 0
    end
    local e
    if ok then ok, e = pcall(simpledone, S, st, neg, sig) else e = st end
    ok, e = after(S, ok, e, my, last)
    return done(S, argv, nil, L, nil, ok, e)
  end
  -- what R.resolve gives for name in bash, when it is a function, a bash builtin, then a special builtin or a shared
  -- one: its implementation, kind and function; nil for anything else
  local function inshell(S, name)
    local fn = S.funcs[name]
    local impl, kind = fn, "function"
    if not fn and not (S.bdisabled and S.bdisabled[name]) then
      impl, kind = BB[name], "builtin"
      if not impl and name ~= "bash" and name ~= "ps" then
        impl = B[name]
        if impl and R.special[name] then kind = "special" end
      end
    end
    if impl and not find(name, "\0", 1, true) then return impl, kind, fn end
  end
  -- the state where R.exec would take such a command straight to invoke (nothing to trace, ask, restrict or launch)
  local function plain(S)
    return not S.restricted and not S.zsh and not S.opts.posix and not S.opts.xtrace and #hooks == 0 and not S.lsh
      and not S.stagefn and not S.tail and not S.oneshot and not R.direct and not S.xtdone and S.bash
  end
  -- R.exec for a command under its redirections (S.rdl, from R.simple), when it is such a command: its status
  function X.rdexec(S, argv)
    local name = argv[1]
    if not plain(S) then return nil end
    local impl, kind = inshell(S, name)
    if not impl then return nil end
    local rdl = S.rdl
    S.rdl = nil
    local ok, r = invoke(S, argv, kind, impl, nil, nil, rdl)
    if not ok then error(r, 0) end
    return r or 0
  end
  function X.simple(S, argv, assigns, rd, line, neg)
    local name = argv[1]
    if name and not rd and not assigns and not S.rdl and not X.tracef and not S.darr and not S.bgnull and plain(S) then
      local impl, kind, fn = inshell(S, name)
      if impl then
        return fast(S, argv, line, neg, fn, kind, impl)
      end
    end
    local L = S.clev or 0
    S.clev = L + 1
    local bang0 = S.bang
    -- (without redirections nothing before the command's own pcall in run1 raises: no second pcall)
    local ok, e
    if rd then
      local okp, e1, e2 = pcall(run1, S, argv, assigns, rd, line, neg)
      if okp then ok, e = e1, e2 else ok, e = false, e1 end
    else
      ok, e = run1(S, argv, assigns, rd, line, neg)
    end
    return done(S, argv, rd, L, bang0, ok, e)
  end
end
