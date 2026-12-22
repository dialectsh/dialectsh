-- SPDX-License-Identifier: MIT
-- rt/bash_options.lua: builtin argument checks and shell options.
local R, vp = R, vp
local X = R.need("bash")
local BB = X.BB
local concat, sort = table.concat, table.sort
local sub, find, match, gsub, format = string.sub, string.find, string.match, string.gsub, string.format
local tointeger = math.tointeger
local say = X.say

-- (a missing option argument: the message and, as bash, the builtin's synopsis)
local SYNOPSIS = {read = "read [-rs] [-a array] [-d delim] [-n nchars] [-N nchars] [-p prompt] [-t timeout] [-u fd] [name ...]",
  printf = "printf [-v var] format [arguments]"}
local function usage(S, name, m)
  say(S, name .. ": " .. m)
  if SYNOPSIS[name] then
    vp.write(2, name .. ": usage: " .. SYNOPSIS[name] .. "\n")
  end
  S.pfatal = true
  return 2
end
-- an error that ends a posix-mode shell in a special builtin, unless its status is being tested (||, if, !: as for
-- set -e) or it was run through command; always: even then (a missing file for .)
local function pf(S, n, always)
  S.pfatal = always and 2 or 1
  return n
end
-- (bash: the command is abandoned, status 2; under -c that ends the shell, status 1)
local function toomany(S, name)
  say(S, name .. ": too many arguments")
  if S.script or S.forkone and (S.forkone == "c" or S.forkone == #S.frames) then
    error({k = "exit", n = 1, err = true}, 0)
  end
  -- (otherwise back to the top, past eval and functions, and set -e does not see it)
  error({k = "abort", n = 2, soft = true, top = true, noee = true}, 0)
end
-- a count or status operand (shift, return, break, continue, exit): decimal only, blanks and a sign allowed, in 64
-- bits (bash: 0x10, 1e1 and a number past 64 bits are no numbers there)
function X.decint(v)
  local n = v and match(v, "^%s*[-+]?%d+%s*$") and tonumber(v)
  return math.type(n) == "integer" and n or nil
end
-- a descriptor given to read -u or mapfile -u: decimal (blanks and a sign around it allowed), within an int
function X.fdarg(v)
  local n = v and match(v, "^%s*[-+]?%d+%s*$") and tointeger(tonumber(v))
  if not n or n < 0 or n > 2147483647 then
    return nil
  end
  return n
end
-- options a builtin does not take (bash: any word -X before the operands, but --)
local function noopts(S, a, name, use)
  local i = 2
  if a[i] and match(a[i], "^%-.") then
    if a[i] == "--" then
      return 3
    end
    say(S, name .. ": " .. sub(a[i], 1, 2) .. ": invalid option")
    vp.write(2, name .. ": usage: " .. use .. "\n")
    S.pfatal = true
    return nil
  end
  return i
end
local function out(s)
  R.out(s)
end

-- options ------------------------------------------------------------------------------------------
local SETO = {a = "allexport", B = "braceexpand", e = "errexit", E = "errtrace", f = "noglob", h = "hashall", H = "histexpand",
  k = "keyword", m = "monitor", n = "noexec", P = "physical", p = "privileged", t = "onecmd", T = "functrace",
  u = "nounset", v = "verbose", x = "xtrace", C = "noclobber", b = "notify"}
local LONGO = {"allexport", "braceexpand", "emacs", "errexit", "errtrace", "functrace", "hashall", "histexpand", "history",
  "ignoreeof", "interactive-comments", "keyword", "monitor", "noclobber", "noexec", "noglob", "nolog", "notify", "nounset",
  "onecmd", "physical", "pipefail", "posix", "privileged", "verbose", "vi", "xtrace"}
local LONGSET = {}
for _, n in ipairs(LONGO) do
  LONGSET[n] = true
end
local DEFON = {braceexpand = true, hashall = true, ["interactive-comments"] = true}
local function opton(S, n)
  if n == "interactive-comments" then
    return S.shopt.interactive_comments ~= false
  end
  if n == "ignoreeof" then
    local r, l = S.vars.IGNOREEOF, S.vars.ignoreeof
    return r ~= nil and r.v ~= nil or l ~= nil and l.v ~= nil
  end
  if S.opts[n] ~= nil then
    return S.opts[n] and true or false
  end
  if S.optoff and S.optoff[n] then
    return false
  end
  return DEFON[n] or false
end
-- $-: the short flags in bash's order, then c or s
local DASH = {{"a", "allexport"}, {"b", "notify"}, {"e", "errexit"}, {"f", "noglob"}, {"h", "hashall"}, {"k", "keyword"},
  {"m", "monitor"}, {"n", "noexec"}, {"p", "privileged"}, {"t", "onecmd"}, {"u", "nounset"}, {"v", "verbose"}, {"x", "xtrace"},
  {"B", "braceexpand"}, {"C", "noclobber"}, {"E", "errtrace"}, {"H", "histexpand"}, {"P", "physical"}, {"T", "functrace"}}
function X.dashflags(S)
  local o = {}
  for _, f in ipairs(DASH) do
    if opton(S, f[2]) then
      o[#o + 1] = f[1]
    end
    if f[1] == "p" and S.restricted then o[#o + 1] = "r" end
    if f[1] == "h" and S.inter then
      o[#o + 1] = "i"
    end
  end
  -- (-s with -c: both)
  if S.cname then
    o[#o + 1] = "c"
  end
  if S.forcestdin or S.dashs then
    o[#o + 1] = "s"
  end
  return concat(o)
end
function X.optset(S, n)
  return LONGSET[n] and opton(S, n)
end
function X.shellopts(S)
  local o = {}
  for _, n in ipairs(LONGO) do
    if opton(S, n) or n == "xtrace" and S.xtps4 then
      o[#o + 1] = n
    end
  end
  return concat(o, ":")
end
local SHOPTS = {"array_expand_once", "assoc_expand_once", "autocd", "bash_source_fullpath", "cdable_vars", "cdspell", "checkhash",
  "checkjobs", "checkwinsize", "cmdhist", "compat31", "compat32", "compat40", "compat41", "compat42", "compat43", "compat44",
  "complete_fullquote", "direxpand", "dirspell", "dotglob", "execfail", "expand_aliases", "extdebug", "extglob", "extquote",
  "failglob", "force_fignore", "globasciiranges", "globskipdots", "globstar", "gnu_errfmt", "histappend", "histreedit",
  "histverify", "hostcomplete", "huponexit", "inherit_errexit", "interactive_comments", "lastpipe", "lithist", "localvar_inherit",
  "localvar_unset", "login_shell", "mailwarn", "no_empty_cmd_completion", "nocaseglob", "nocasematch", "noexpand_translation",
  "nullglob", "patsub_replacement", "progcomp", "progcomp_alias", "promptvars", "restricted_shell", "shift_verbose",
  "sourcepath", "varredir_close", "xpg_echo"}
local SHOPTSET = {}
for _, n in ipairs(SHOPTS) do
  SHOPTSET[n] = true
end
X.SHOPTSET = SHOPTSET
function X.bashopts(S)
  local o = {}
  for _, n in ipairs(SHOPTS) do
    if S.shopt[n] then
      o[#o + 1] = n
    end
  end
  return concat(o, ":")
end

-- a function's first line as declare -f and type show it (a name that would read as an assignment keeps the keyword)
function X.fhead(n)
  return (match(n, "^[%a_][%w_]*%+?=") and "function " or "") .. n .. " () \n"
end
local setopt
function X.setopt(S, n, on)
  return setopt(S, n, on)
end
function setopt(S, n, on)
  if not LONGSET[n] then
    return false
  end
  if n == "interactive-comments" then
    S.shopt.interactive_comments = on and true or false
    return true
  end
  -- (ignoreeof is IGNOREEOF set: on sets it to 10, off unsets it, bash)
  -- (off unsets ignoreeof too, which also turns it on, bash)
  if n == "ignoreeof" then
    if on then
      pcall(X.assign, S, "IGNOREEOF", nil, false, "10")
    else
      for _, v in ipairs({"IGNOREEOF", "ignoreeof"}) do
        local r = S.vars[v]
        if r and not r.ro then
          BB.unset(S, {"unset", v})
        end
      end
    end
    return true
  end
  local was = S.opts[n]
  if on then
    S.opts[n] = true
  else
    S.opts[n] = nil
    S.optoff = S.optoff or {}
    S.optoff[n] = true
  end
  if on and S.optoff then
    S.optoff[n] = nil
  end
  if n == "posix" then
    -- (set again while on: expand_aliases stays as it is)
    -- (bash: posix mode expands aliases; leaving it stops)
    if on and not was or not on and S.posixsv then
      S.shopt.expand_aliases = on and true or false
    end
    if on and not S.posixsv then
      S.posixsv = {sv = S.shopt.shift_verbose}
      S.shopt.inherit_errexit, S.shopt.shift_verbose, S.shopt.interactive_comments = true, true, true
      -- (one declared without a value gets it, its attributes kept; -a exports it, bash)
      local r = S.vars.POSIXLY_CORRECT
      if not r then
        r = {}
        S.vars.POSIXLY_CORRECT = r
      end
      if r.v == nil and not r.a and not r.A and not r.ro then
        if r.i or r.uc or r.lc then
          pcall(X.assign, S, "POSIXLY_CORRECT", nil, false, "y")
        else
          r.v = "y"
          r.decl = nil
        end
        if S.opts.allexport then
          r.x = true
        end
      end
    elseif not on and S.posixsv then
      S.shopt.shift_verbose = S.posixsv.sv
      S.posixsv = nil
      S.vars.POSIXLY_CORRECT = nil
    end
  end
  if on and (n == "vi" or n == "emacs") then
    local other = n == "vi" and "emacs" or "vi"
    S.opts[other] = nil
    S.optoff = S.optoff or {}
    S.optoff[other] = true
  end
  return true
end

-- set's listing: every variable, bash's dynamic arrays and _ included, its lazily made ones (RANDOM, LINENO, ...)
-- left out; a value quoted only when it holds characters special to the shell
local SETHIDE = {RANDOM = true, SRANDOM = true, SECONDS = true, LINENO = true, BASHPID = true, EPOCHSECONDS = true,
  EPOCHREALTIME = true, HISTCMD = true, BASH_COMMAND = true, BASH_SUBSHELL = true, BASH_ARGV0 = true, BASH_MONOSECONDS = true}
local function setq(v, S)
  if v == "" then
    return ""
  end
  if S and S.opts.posix then
    -- posix mode: single quotes (never $'...'), for the shell's own special characters only
    if find(v, "[%s'\"\\$`|&;<>()*?%[%]{}^!]") or find(v, "^[~#]") or find(v, "[=:]~") then
      return "'" .. gsub(v, "'", "'\\''") .. "'"
    end
    return v
  end
  if find(v, "[%s'\"\\$`|&;<>()*?%[%]{}^!%c\127]") or find(v, "^[~#]") or find(v, "[=:]~") or X.needc(v) then
    return X.quote(v)
  end
  return v
end
function X.restrict(S)
  S.restricted = true
  S.shopt.restricted_shell = true
  for _, name in ipairs({"PATH", "SHELL", "ENV", "BASH_ENV", "HISTFILE"}) do
    S.vars[name] = S.vars[name] or {}
    S.vars[name].ro = true
  end
end

BB.set = function(S, a)
  if #a == 1 then
    -- (first: the listing reads the lazy arrays)
    local dl = X.dynlisted(S)
    local names = X.varnames(S)
    for _, n in ipairs(names) do
      local r = S.vars[n]
      if r or not SETHIDE[n] or n == "RANDOM" and S.rcur or n == "SECONDS" and S.seclast then
        -- (bash's appears once completion is used)
        if n == "COMP_WORDBREAKS" and r and r.v == X.WORDBREAKS then
          r = nil
          n = nil
        end
        if n then
          local lz = not r and dl[n]
          if lz and (lz.a and not next(lz.a) or lz.A and not next(lz.A))
            and (n == "DIRSTACK" or n == "GROUPS" or n == "BASH_ARGC" or n == "BASH_ARGV" or n == "BASH_ALIASES" or n == "BASH_CMDS") then
            r = lz
          end
          if not r and (n == "RANDOM" or n == "SECONDS") then
            r = dl[n]
          end
          r = r or X.rec(S, n) or X.dynrec(S, n)
          if r and (r.a or r.A) then
            out(n .. "=" .. match(X.declform(S, n, r), "^declare %S+ [^=]*=(.*)$") .. "\n")
          elseif r and r.v ~= nil then
            out(n .. "=" .. setq(r.v, S) .. "\n")
          end
        end
      end
    end
    -- then the functions (not in posix mode)
    if not S.opts.posix then
      local k = {}
      for n in pairs(S.funcs) do
        k[#k + 1] = n
      end
      sort(k)
      for _, n in ipairs(k) do
        out(X.fhead(n) .. ((S.ftext or {})[n] or "{ \n    :\n}") .. "\n")
      end
    end
    return 0
  end
  local function oname(w)
    return w ~= nil and w ~= "" and not match(w, "^[-+]")
  end
  local SETUSAGE = "set: usage: set [-abefhkmnptuvxBCEHPT] [-o option-name] [--] [-] [arg ...]\n"
  do
    local j = 2
    while a[j] do
      local x = a[j]
      if x == "--" or x == "-" or x == "+" then
        break
      end
      local s, fl = match(x, "^([-+])(.+)$")
      if not s then
        break
      end
      local takes = false
      for c in fl:gmatch(".") do
        if c == "o" then
          takes = true
        elseif not (SETO[c] or c == "r") then
          say(S, "set: " .. s .. c .. ": invalid option")
          vp.write(2, SETUSAGE)
          return pf(S, 2)
        end
      end
      j = j + 1
      if takes and oname(a[j]) then
        j = j + 1
      end
    end
  end
  local i = 2
  while a[i] do
    local x = a[i]
    -- (an option before them is in force too: set -n -- a)
    if x == "--" then
      S.pos = table.move(a, i + 1, #a, 1, {})
      S.posset = (S.posset or 0) + 1
      X.dbgsync(S)
      return 0
    end
    if x == "-" then
      S.opts.xtrace = nil
      S.opts.verbose = nil
      i = i + 1
      if a[i] then
        S.pos = table.move(a, i, #a, 1, {})
        S.posset = (S.posset or 0) + 1
      end
      X.dbgsync(S)
      return 0
    end
    -- (fl "": a lone +, passed over as bash does)
    local s, fl = match(x, "^([-+])(.*)$")
    if not s then
      break
    end
    local on = s == "-"
    for c in fl:gmatch(".") do
      if c == "o" then
        local n = a[i + 1]
        if not oname(n) then
          for _, v in ipairs(LONGO) do
            if on then
              out(format("%-15s\t%s\n", v, opton(S, v) and "on" or "off"))
            else
              out("set " .. (opton(S, v) and "-o " or "+o ") .. v .. "\n")
            end
          end
        else
          i = i + 1
          if not setopt(S, n, on) then
            say(S, "set: " .. n .. ": invalid option name")
            return pf(S, 2)
          end
        end
      elseif SETO[c] then
        setopt(S, SETO[c], on)
      elseif c == "r" and on then
        X.restrict(S)
      elseif c == "r" then
        if S.restricted then
          say(S, "set: +r: cannot unset")
          return 1
        end
      else
        say(S, "set: " .. s .. c .. ": invalid option")
        vp.write(2, SETUSAGE)
        return pf(S, 1)
      end
      -- (after a lone +: those before stay)
    end
    i = i + 1
  end
  if i <= #a then
    S.pos = table.move(a, i, #a, 1, {})
    S.posset = (S.posset or 0) + 1
  end
  X.dbgsync(S)
  return 0
end

BB.shopt = function(S, a)
  local i, mode, quiet, prn, ouse = 2, nil, false, false, false
  local seen_s, seen_u
  while a[i] and match(a[i], "^%-.") do
    if a[i] == "--" then
      i = i + 1
      break
    end
    if match(a[i], "^%-%-") then
      say(S, "shopt: --: invalid option")
      vp.write(2, "shopt: usage: shopt [-pqsu] [-o] [optname ...]\n")
      return 2
    end
    for c in sub(a[i], 2):gmatch(".") do
      if c == "s" then
        mode = "s"
        seen_s = true
      elseif c == "u" then
        mode = "u"
        seen_u = true
      elseif c == "q" then
        quiet = true
      elseif c == "p" then
        prn = true
      elseif c == "o" then
        ouse = true
      else
        say(S, "shopt: -" .. c .. ": invalid option")
        vp.write(2, "shopt: usage: shopt [-pqsu] [-o] [optname ...]\n")
        return 2
      end
    end
    i = i + 1
  end
  if seen_s and seen_u then
    say(S, "shopt: cannot set and unset shell options simultaneously")
    return 1
  end
  local names = table.move(a, i, #a, 1, {})
  local list = ouse and LONGO or SHOPTS
  local function get(n)
    if ouse then
      return opton(S, n)
    end
    return S.shopt[n] and true or false
  end
  local function valid(n)
    if ouse then
      return LONGSET[n]
    end
    return SHOPTSET[n]
  end
  local function show(n, w)
    local on = get(n)
    if prn then
      out((ouse and "set " .. (on and "-o " or "+o ") or "shopt " .. (on and "-s " or "-u ")) .. n .. "\n")
    else
      out(format("%-" .. (w or 20) .. "s\t%s\n", n, on and "on" or "off"))
    end
  end
  if #names == 0 then
    for _, n in ipairs(list) do
      local on = get(n)
      if not mode or (mode == "s") == on then
        if not quiet then
          show(n, ouse and 15 or 20)
        end
      end
    end
    return 0
  end
  local st = 0
  for _, n in ipairs(names) do
    -- (with -o: set's wording, and setting or unsetting one is no failure, bash)
    if not valid(n) then
      say(S, "shopt: " .. n .. ": invalid " .. (ouse and "" or "shell ") .. "option name")
      if not (ouse and mode) then
        st = 1
      end
    elseif mode then
      if n == "assoc_expand_once" or n == "array_expand_once" then
        S.shopt.assoc_expand_once = mode == "s"
        S.shopt.array_expand_once = mode == "s"
      end
      -- (login_shell and restricted_shell: only looked at, bash)
      if n == "login_shell" or n == "restricted_shell" then
      elseif ouse then
        setopt(S, n, mode == "s")
      else
        S.shopt[n] = mode == "s"
        if n == "extdebug" then
          setopt(S, "functrace", mode == "s")
          setopt(S, "errtrace", mode == "s")
        end
      end
    else
      if not get(n) then
        st = 1
      end
      if not quiet then
        show(n)
      end
    end
  end
  return st
end

return {
  usage = usage,
  pf = pf,
  toomany = toomany,
  noopts = noopts,
  out = out,
  opton = opton,
  setopt = setopt,
  SETO = SETO,
  SHOPTSET = SHOPTSET,
  LONGO = LONGO,
  SHOPTS = SHOPTS,
}
