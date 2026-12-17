-- rt/bash_b.lua - bash builtins and startup. SPDX-License-Identifier: MIT
-- Behaviour from the bash manual and black-box comparison with GNU bash (never its sources).
local R, vp = R, vp
local X = R.need("bash")
local B, BB = R.builtin, X.BB
local concat, sort = table.concat, table.sort
local sub, find, match, gsub, byte, char, format = string.sub, string.find, string.match, string.gsub, string.byte, string.char, string.format
local tointeger = math.tointeger
local say, scalar, isname = X.say, X.scalar, X.isname

-- (a missing option argument: the message and, as bash, the builtin's synopsis)
local SYNOPSIS = {read = "read [-rs] [-a array] [-d delim] [-n nchars] [-N nchars] [-p prompt] [-t timeout] [-u fd] [name ...]",
  printf = "printf [-v var] format [arguments]"}
local function usage(S, name, m) say(S, name .. ": " .. m) if SYNOPSIS[name] then vp.write(2, name .. ": usage: " .. SYNOPSIS[name] .. "\n") end S.pfatal = true return 2 end
-- an error that ends a posix-mode shell in a special builtin, unless its status is being tested (||, if, !: as for
-- set -e) or it was run through command; always: even then (a missing file for .)
local function pf(S, n, always) S.pfatal = always and 2 or 1 return n end
-- (bash: the command is abandoned, status 2; under -c that ends the shell, status 1)
local function toomany(S, name) say(S, name .. ": too many arguments")
  if S.script or S.forkone and (S.forkone == "c" or S.forkone == #S.frames) then error({k = "exit", n = 1, err = true}, 0) end
  -- (otherwise back to the top, past eval and functions, and set -e does not see it)
  error({k = "abort", n = 2, soft = true, top = true, noee = true}, 0) end
-- a count or status operand (shift, return, break, continue, exit): decimal only, blanks and a sign allowed, in 64
-- bits (bash: 0x10, 1e1 and a number past 64 bits are no numbers there)
function X.decint(v) local n = v and match(v, "^%s*[-+]?%d+%s*$") and tonumber(v) return math.type(n) == "integer" and n or nil end
-- a descriptor given to read -u or mapfile -u: decimal (blanks and a sign around it allowed), within an int
function X.fdarg(v) local n = v and match(v, "^%s*[-+]?%d+%s*$") and tointeger(tonumber(v))
  if not n or n < 0 or n > 2147483647 then return nil end return n end
-- options a builtin does not take (bash: any word -X before the operands, but --)
local function noopts(S, a, name, use)
  local i = 2
  if a[i] and match(a[i], "^%-.") then
    if a[i] == "--" then return 3 end
    say(S, name .. ": " .. sub(a[i], 1, 2) .. ": invalid option") vp.write(2, name .. ": usage: " .. use .. "\n") S.pfatal = true return nil
  end
  return i
end
local function out(s) R.out(s) end

-- options ------------------------------------------------------------------------------------------
local SETO = {a = "allexport", B = "braceexpand", e = "errexit", E = "errtrace", f = "noglob", h = "hashall", H = "histexpand",
  k = "keyword", m = "monitor", n = "noexec", P = "physical", p = "privileged", t = "onecmd", T = "functrace",
  u = "nounset", v = "verbose", x = "xtrace", C = "noclobber", b = "notify"}
local LONGO = {"allexport", "braceexpand", "emacs", "errexit", "errtrace", "functrace", "hashall", "histexpand", "history",
  "ignoreeof", "interactive-comments", "keyword", "monitor", "noclobber", "noexec", "noglob", "nolog", "notify", "nounset",
  "onecmd", "physical", "pipefail", "posix", "privileged", "verbose", "vi", "xtrace"}
local LONGSET = {} for _, n in ipairs(LONGO) do LONGSET[n] = true end
local DEFON = {braceexpand = true, hashall = true, ["interactive-comments"] = true}
local function opton(S, n) if n == "interactive-comments" then return S.shopt.interactive_comments ~= false end if n == "ignoreeof" then local r, l = S.vars.IGNOREEOF, S.vars.ignoreeof return r ~= nil and r.v ~= nil or l ~= nil and l.v ~= nil end if S.opts[n] ~= nil then return S.opts[n] and true or false end if S.optoff and S.optoff[n] then return false end return DEFON[n] or false end
-- $-: the short flags in bash's order, then c or s
local DASH = {{"a", "allexport"}, {"b", "notify"}, {"e", "errexit"}, {"f", "noglob"}, {"h", "hashall"}, {"k", "keyword"},
  {"m", "monitor"}, {"n", "noexec"}, {"p", "privileged"}, {"t", "onecmd"}, {"u", "nounset"}, {"v", "verbose"}, {"x", "xtrace"},
  {"B", "braceexpand"}, {"C", "noclobber"}, {"E", "errtrace"}, {"H", "histexpand"}, {"P", "physical"}, {"T", "functrace"}}
function X.dashflags(S)
  local o = {}
  for _, f in ipairs(DASH) do if opton(S, f[2]) then o[#o + 1] = f[1] end if f[1] == "h" and S.inter then o[#o + 1] = "i" end end
  -- (-s with -c: both)
  if S.cname then o[#o + 1] = "c" end if S.forcestdin or S.dashs then o[#o + 1] = "s" end
  return concat(o)
end
function X.optset(S, n) return LONGSET[n] and opton(S, n) end
function X.shellopts(S) local o = {} for _, n in ipairs(LONGO) do if opton(S, n) or n == "xtrace" and S.xtps4 then o[#o + 1] = n end end return concat(o, ":") end
local SHOPTS = {"array_expand_once", "assoc_expand_once", "autocd", "bash_source_fullpath", "cdable_vars", "cdspell", "checkhash",
  "checkjobs", "checkwinsize", "cmdhist", "compat31", "compat32", "compat40", "compat41", "compat42", "compat43", "compat44",
  "complete_fullquote", "direxpand", "dirspell", "dotglob", "execfail", "expand_aliases", "extdebug", "extglob", "extquote",
  "failglob", "force_fignore", "globasciiranges", "globskipdots", "globstar", "gnu_errfmt", "histappend", "histreedit",
  "histverify", "hostcomplete", "huponexit", "inherit_errexit", "interactive_comments", "lastpipe", "lithist", "localvar_inherit",
  "localvar_unset", "login_shell", "mailwarn", "no_empty_cmd_completion", "nocaseglob", "nocasematch", "noexpand_translation",
  "nullglob", "patsub_replacement", "progcomp", "progcomp_alias", "promptvars", "restricted_shell", "shift_verbose",
  "sourcepath", "varredir_close", "xpg_echo"}
local SHOPTSET = {} for _, n in ipairs(SHOPTS) do SHOPTSET[n] = true end
X.SHOPTSET = SHOPTSET
function X.bashopts(S) local o = {} for _, n in ipairs(SHOPTS) do if S.shopt[n] then o[#o + 1] = n end end return concat(o, ":") end

-- a function's first line as declare -f and type show it (a name that would read as an assignment keeps the keyword)
function X.fhead(n) return (match(n, "^[%a_][%w_]*%+?=") and "function " or "") .. n .. " () \n" end
local setopt
function X.setopt(S, n, on) return setopt(S, n, on) end
function setopt(S, n, on)
  if not LONGSET[n] then return false end
  if n == "interactive-comments" then S.shopt.interactive_comments = on and true or false return true end
  -- (ignoreeof is IGNOREEOF set: on sets it to 10, off unsets it, bash)
  -- (off unsets ignoreeof too, which also turns it on, bash)
  if n == "ignoreeof" then if on then pcall(X.assign, S, "IGNOREEOF", nil, false, "10") else for _, v in ipairs({"IGNOREEOF", "ignoreeof"}) do local r = S.vars[v] if r and not r.ro then BB.unset(S, {"unset", v}) end end end return true end
  local was = S.opts[n]
  if on then S.opts[n] = true else S.opts[n] = nil S.optoff = S.optoff or {} S.optoff[n] = true end
  if on and S.optoff then S.optoff[n] = nil end
  if n == "posix" then
    -- (set again while on: expand_aliases stays as it is)
    if on and not was or not on and S.posixsv then S.shopt.expand_aliases = on and true or false end -- (bash: posix mode expands aliases; leaving it stops)
    if on and not S.posixsv then
      S.posixsv = {sv = S.shopt.shift_verbose}
      S.shopt.inherit_errexit, S.shopt.shift_verbose, S.shopt.interactive_comments = true, true, true
      -- (one declared without a value gets it, its attributes kept; -a exports it, bash)
      local r = S.vars.POSIXLY_CORRECT
      if not r then r = {} S.vars.POSIXLY_CORRECT = r end
      if r.v == nil and not r.a and not r.A and not r.ro then
        if r.i or r.uc or r.lc then pcall(X.assign, S, "POSIXLY_CORRECT", nil, false, "y") else r.v = "y" r.decl = nil end
        if S.opts.allexport then r.x = true end end
    elseif not on and S.posixsv then
      S.shopt.shift_verbose = S.posixsv.sv S.posixsv = nil
      S.vars.POSIXLY_CORRECT = nil
    end
  end
  if on and n == "vi" and S.editing and not S.vinoted then S.vinoted = true say(S, "vi keys are not built; the emacs keys stay") end
  if on and (n == "vi" or n == "emacs") then local other = n == "vi" and "emacs" or "vi" S.opts[other] = nil S.optoff = S.optoff or {} S.optoff[other] = true end
  return true
end

-- set's listing: every variable, bash's dynamic arrays and _ included, its lazily made ones (RANDOM, LINENO, ...)
-- left out; a value quoted only when it holds characters special to the shell
local SETHIDE = {RANDOM = true, SRANDOM = true, SECONDS = true, LINENO = true, BASHPID = true, EPOCHSECONDS = true,
  EPOCHREALTIME = true, HISTCMD = true, BASH_COMMAND = true, BASH_SUBSHELL = true, BASH_ARGV0 = true, BASH_MONOSECONDS = true}
local function setq(v, S)
  if v == "" then return "" end
  if S and S.opts.posix then -- posix mode: single quotes (never $'...'), for the shell's own special characters only
    if find(v, "[%s'\"\\$`|&;<>()*?%[%]{}^!]") or find(v, "^[~#]") or find(v, "[=:]~") then return "'" .. gsub(v, "'", "'\\''") .. "'" end
    return v end
  if find(v, "[%s'\"\\$`|&;<>()*?%[%]{}^!%c\127]") or find(v, "^[~#]") or find(v, "[=:]~") or X.needc(v) then return X.quote(v) end
  return v
end
BB.set = function(S, a)
  if #a == 1 then
    local dl = X.dynlisted(S) -- (first: the listing reads the lazy arrays)
    local names = X.varnames(S)
    for _, n in ipairs(names) do
      local r = S.vars[n]
      if r or not SETHIDE[n] or n == "RANDOM" and S.rcur or n == "SECONDS" and S.seclast then
        if n == "COMP_WORDBREAKS" and r and r.v == X.WORDBREAKS then r = nil n = nil end -- (bash's appears once completion is used)
        if n then
          local lz = not r and dl[n]
          if lz and (lz.a and not next(lz.a) or lz.A and not next(lz.A)) and (n == "DIRSTACK" or n == "GROUPS" or n == "BASH_ARGC" or n == "BASH_ARGV" or n == "BASH_ALIASES" or n == "BASH_CMDS") then r = lz end
          if not r and (n == "RANDOM" or n == "SECONDS") then r = dl[n] end
          r = r or X.rec(S, n) or X.dynrec(S, n)
          if r and (r.a or r.A) then out(n .. "=" .. match(X.declform(S, n, r), "^declare %S+ [^=]*=(.*)$") .. "\n")
          elseif r and r.v ~= nil then out(n .. "=" .. setq(r.v, S) .. "\n") end
        end
      end
    end
    -- then the functions (not in posix mode)
    if not S.opts.posix then
      local k = {} for n in pairs(S.funcs) do k[#k + 1] = n end sort(k)
      for _, n in ipairs(k) do out(X.fhead(n) .. ((S.ftext or {})[n] or "{ \n    :\n}") .. "\n") end
    end
    return 0
  end
  local function oname(w) return w ~= nil and w ~= "" and not match(w, "^[-+]") end
  local SETUSAGE = "set: usage: set [-abefhkmnptuvxBCEHPT] [-o option-name] [--] [-] [arg ...]\n"
  do local j = 2
    while a[j] do
      local x = a[j]
      if x == "--" or x == "-" or x == "+" then break end
      local s, fl = match(x, "^([-+])(.+)$")
      if not s then break end
      local takes = false
      for c in fl:gmatch(".") do
        if c == "o" then takes = true
        elseif not (SETO[c] or c == "r") then say(S, "set: " .. s .. c .. ": invalid option") vp.write(2, SETUSAGE) return pf(S, 2) end
      end
      j = j + 1
      if takes and oname(a[j]) then j = j + 1 end
    end
  end
  local i = 2
  while a[i] do
    local x = a[i]
    -- (an option before them is in force too: set -n -- a)
    if x == "--" then S.pos = table.move(a, i + 1, #a, 1, {}) S.posset = (S.posset or 0) + 1 X.dbgsync(S) return 0 end
    if x == "-" then S.opts.xtrace = nil S.opts.verbose = nil i = i + 1 if a[i] then S.pos = table.move(a, i, #a, 1, {}) S.posset = (S.posset or 0) + 1 end X.dbgsync(S) return 0 end
    local s, fl = match(x, "^([-+])(.*)$") -- (fl "": a lone +, passed over as bash does)
    if not s then break end
    local on = s == "-"
    for c in fl:gmatch(".") do
      if c == "o" then
        local n = a[i + 1]
        if not oname(n) then
          for _, v in ipairs(LONGO) do
            if on then out(format("%-15s\t%s\n", v, opton(S, v) and "on" or "off"))
            else out("set " .. (opton(S, v) and "-o " or "+o ") .. v .. "\n") end
          end
        else
          i = i + 1
          if not setopt(S, n, on) then say(S, "set: " .. n .. ": invalid option name") return pf(S, 2) end
        end
      elseif SETO[c] then setopt(S, SETO[c], on)
      elseif c == "r" and on then say(S, "set: -r: restricted mode is not supported by dialectsh") return 2
      elseif c == "r" then -- (+r: passed over)
      else say(S, "set: " .. s .. c .. ": invalid option") vp.write(2, SETUSAGE) return pf(S, 1) end -- (after a lone +: those before stay)
    end
    i = i + 1
  end
  if i <= #a then S.pos = table.move(a, i, #a, 1, {}) S.posset = (S.posset or 0) + 1 end
  X.dbgsync(S)
  return 0
end

BB.shopt = function(S, a)
  local i, mode, quiet, prn, ouse = 2, nil, false, false, false
  local seen_s, seen_u
  while a[i] and match(a[i], "^%-.") do
    if a[i] == "--" then i = i + 1 break end
    if match(a[i], "^%-%-") then say(S, "shopt: --: invalid option") vp.write(2, "shopt: usage: shopt [-pqsu] [-o] [optname ...]\n") return 2 end
    for c in sub(a[i], 2):gmatch(".") do
      if c == "s" then mode = "s" seen_s = true elseif c == "u" then mode = "u" seen_u = true elseif c == "q" then quiet = true elseif c == "p" then prn = true elseif c == "o" then ouse = true
      else say(S, "shopt: -" .. c .. ": invalid option") vp.write(2, "shopt: usage: shopt [-pqsu] [-o] [optname ...]\n") return 2 end
    end
    i = i + 1
  end
  if seen_s and seen_u then say(S, "shopt: cannot set and unset shell options simultaneously") return 1 end
  local names = table.move(a, i, #a, 1, {})
  local list = ouse and LONGO or SHOPTS
  local function get(n) if ouse then return opton(S, n) end return S.shopt[n] and true or false end
  local function valid(n) if ouse then return LONGSET[n] end return SHOPTSET[n] end
  local function show(n, w)
    local on = get(n)
    if prn then out((ouse and "set " .. (on and "-o " or "+o ") or "shopt " .. (on and "-s " or "-u ")) .. n .. "\n")
    else out(format("%-" .. (w or 20) .. "s\t%s\n", n, on and "on" or "off")) end
  end
  if #names == 0 then
    for _, n in ipairs(list) do
      local on = get(n)
      if not mode or (mode == "s") == on then if not quiet then show(n, ouse and 15 or 20) end end
    end
    return 0
  end
  local st = 0
  for _, n in ipairs(names) do
    -- (with -o: set's wording, and setting or unsetting one is no failure, bash)
    if not valid(n) then say(S, "shopt: " .. n .. ": invalid " .. (ouse and "" or "shell ") .. "option name") if not (ouse and mode) then st = 1 end
    elseif mode then
      if n == "assoc_expand_once" or n == "array_expand_once" then S.shopt.assoc_expand_once = mode == "s" S.shopt.array_expand_once = mode == "s" end
      -- (login_shell and restricted_shell: only looked at, bash)
      if n == "login_shell" or n == "restricted_shell" then
      elseif ouse then setopt(S, n, mode == "s") else S.shopt[n] = mode == "s"
        if n == "extdebug" then setopt(S, "functrace", mode == "s") setopt(S, "errtrace", mode == "s") end end
    else
      if not get(n) then st = 1 end
      if not quiet then show(n) end
    end
  end
  return st
end

-- echo, printf -------------------------------------------------------------------------------
BB.echo = function(S, a)
  local i, nl, esc = 2, true, S.shopt.xpg_echo or false
  -- (posix mode with xpg_echo: no options, every word is printed)
  local noopt = esc and S.opts.posix
  while a[i] and match(a[i], "^%-[neE]+$") and not noopt do
    for c in sub(a[i], 2):gmatch(".") do if c == "n" then nl = false elseif c == "e" then esc = true else esc = false end end
    i = i + 1
  end
  local t = concat(a, " ", i)
  if esc then local x, stop = X.escapes(t, false) if stop then out(x) return 0 end t = x end
  local ok, e, no = vp.write(1, nl and t .. "\n" or t)
  if not ok then return X.wfail(S, "echo", e, no) end
  return 0
end

-- a failed write: a closed pipe ends the writer as SIGPIPE would (unless ignored or trapped); else bash's message
function X.wfail(S, who, e, no)
  if no == 32 and S.traps[13] == nil then vp.pending(13) __onsignal(13) end -- the EXIT trap runs first (the pending SIGPIPE is taken)
  say(S, who .. ": write error: " .. tostring(e))
  return 1
end
local function unsigned(x)
  if x >= 0 then return tostring(x) end
  local q = (x >> 1) // 5
  local r = x - q * 10
  return tostring(q) .. tostring(r)
end
-- a numeric argument of printf
local function pnum(S, s, bad, uns)
  if s == nil then return 0 end
  local c = sub(s, 1, 1)
  if c == "'" or c == '"' then
    local r = sub(s, 2)
    if r == "" then return 0 end
    return X.qcode(S, r)
  end
  local t = match(s, "^%s*(.-)$")
  local neg = false
  local body = t
  if sub(body, 1, 1) == "-" then neg = true body = sub(body, 2) elseif sub(body, 1, 1) == "+" then body = sub(body, 2) end
  -- strtoimax: the longest valid prefix in base 16 (0x), 8 (0) or 10; a decimal beyond 64 bits is clamped
  local base, digits, pat = 10, body, "^%d+"
  -- (bash 5.3 also takes 0b: binary)
  if match(body, "^0[xX]") then base, digits, pat = 16, sub(body, 3), "^%x+" elseif match(body, "^0[bB]") then base, digits, pat = 2, sub(body, 3), "^[01]+" elseif match(body, "^0") then base, pat = 8, "^[0-7]+" end
  local lead = match(digits, pat) or ""
  local v, over = 0, false
  for h in lead:gmatch(".") do
    local d = tonumber(h, 16)
    local sh = base == 16 and 60 or base == 2 and 63 or 61 -- the bits a hex/octal/binary digit shifts out
    if over then
    elseif uns then -- strtoumax: 64 bits unsigned
      if base == 10 and (math.ult(1844674407370955161, v) or (v == 1844674407370955161 and d > 5)) then over = true
      elseif base ~= 10 and (v >> sh) ~= 0 then over = true end
    elseif base ~= 10 then
      -- strtoimax: beyond 2^63-1 (2^63 negated) is out of range
      local nv = v * base + d
      if (v >> sh) ~= 0 or (nv < 0 and not (neg and nv == math.mininteger)) then over = true end
    elseif base == 10 and v < 0 then over = true -- (past the least: -2^63 and a digit more)
    elseif base == 10 and (v > (math.maxinteger - d) // 10) then if not (neg and v == (math.maxinteger - d + 1) // 10 and (math.maxinteger - d + 1) % 10 == 0) then over = true end end
    v = v * base + d
  end
  local whole = lead ~= "" and #lead == #digits
  -- (out of range told only of a number that is all digits; text after it makes it invalid, the value clamped)
  if over then
    if whole then say(S, "printf: " .. s .. ": Numerical result out of range") bad[1] = true end
    v = uns and -1 or neg and math.mininteger or math.maxinteger
    if whole then return v end
  else
    if neg then v = -v end
    if whole then return v end
  end
  -- (the wording from how the text starts: 0x hex, 0 octal; a sign or a blank before them makes it a number)
  say(S, "printf: " .. s .. ": " .. (match(s, "^0[xX]") and "invalid hex number" or match(s, "^0%d") and "invalid octal number" or "invalid number"))
  bad[1] = true
  return v
end
-- 'c as a number: the character's code in a multibyte locale (a byte of none: the byte), else the first byte
function X.qcode(S, r)
  if X.ismb(S) then local p = X.mbpieces(sub(r, 1, 4))[1] if #p[1] > 1 or p[3] then return utf8.codepoint(p[1]) end end
  return byte(r)
end
-- LC_NUMERIC as the shell's variables set it (LC_ALL, LC_NUMERIC, LANG), nil for C; and its decimal point (one byte)
function X.numname(S)
  local V = S.vars
  for _, n in ipairs({"LC_ALL", "LC_NUMERIC", "LANG"}) do local r = V[n] if r and r.v and r.v ~= "" then
    if r.v == "C" or r.v == "POSIX" then return nil end return r.v end end
  return nil
end
function X.radix(S)
  local nm = X.numname(S) if not nm then return "." end
  local r = vp.radix(nm) return #r == 1 and r or "."
end
local function pfloat(S, s, bad)
  if s == nil then return 0.0 end
  if s == "" then say(S, "printf: : invalid number") bad[1] = true return 0.0 end
  local c = sub(s, 1, 1)
  if c == "'" or c == '"' then local r = sub(s, 2) local v = r == "" and 0 or X.qcode(S, r) return v, tostring(v) end
  -- strtold: the longest prefix that is a number (blanks before it); what follows makes it invalid, the prefix kept
  local t = match(s, "^%s*(.*)$")
  -- (the decimal point is LC_NUMERIC's, one byte: read as "." here, "." itself then no number's; the text given
  -- to strtold has the locale's again)
  local rx = X.radix(S)
  if rx ~= "." then t = gsub(gsub(t, "%.", "\1"), rx:gsub("%p", "%%%0"), ".") end
  local v, used, text -- (text: the number as written, for strtold)
  local sg, w = match(string.lower(t), "^([+-]?)(%a*)")
  local word = sub(w, 1, 8) == "infinity" and 8 or sub(w, 1, 3) == "inf" and 3 or sub(w, 1, 3) == "nan" and 3 or nil
  -- (nan(chars): its letters, digits and _ in the parentheses taken too)
  if word == 3 and sub(w, 1, 3) == "nan" then local p = match(t, "^%([%w_]*%)", #sg + 4) if p then word = 3 + #p end end
  if word then used = #sg + word
    if sub(w, 1, 1) == "i" then v = sg == "-" and -math.huge or math.huge
    else local nan = 0 / 0 if string.format("%f", nan):sub(1, 1) == "-" then nan = -nan end -- (x86's 0/0 has the sign set)
      v = sg == "-" and -nan or nan end
  else
    local num = match(t, "^[+-]?0[xX]%x*%.?%x*") or match(t, "^[+-]?%d*%.?%d*")
    if match(num, "^[+-]?0[xX]") then local e = match(t, "^[pP][+-]?%d+", #num + 1) if e then num = num .. e end
    else local e = match(t, "^[eE][+-]?%d+", #num + 1) if e then num = num .. e end end
    while #num > 0 and not tonumber(num) do num = sub(num, 1, -2) end -- (0x with no digit: the 0)
    if #num > 0 and not match(num, "%s") then v = tonumber(num) + 0.0 used = #num text = rx ~= "." and gsub(num, "%.", rx) or num
      if v == 0 and match(num, "^%-") then v = -0.0 end end -- (-0: its sign kept)
  end
  -- (an invalid one is not also told out of range: its value is used as read)
  if not v or used < #t then
    say(S, "printf: " .. s .. ": " .. (match(s, "^0[xX]") and "invalid hex number" or match(s, "^0%d") and "invalid octal number" or "invalid number")) bad[1] = true
    return v or 0.0, text, true end
  return v, text
end
local function hexfloat(v, prec, up, flags)
  local sign = (v < 0 or 1 / v < 0) and "-" or find(flags, "+", 1, true) and "+" or find(flags, " ", 1, true) and " " or ""
  v = math.abs(v)
  local body
  if v ~= v then body = "nan" elseif v == math.huge then body = "inf"
  else
    local mi, e = 0, 0
    if v > 0 then
      -- v = m * 2^e with m in [8, 16): m * 16^13 is an integer, exactly
      e = math.floor(math.log(v, 2)) - 3
      local function scale(x, k) while k > 1000 do x = x * 2.0 ^ 1000 k = k - 1000 end while k < -1000 do x = x * 2.0 ^ -1000 k = k + 1000 end return x * 2.0 ^ k end
      local m = scale(v, -e)
      while m >= 16 do m = m / 2 e = e + 1 end while m < 8 do m = m * 2 e = e - 1 end
      mi = math.tointeger(m * 2.0 ^ 52)
    end
    local nd = 13
    if prec and prec < 13 then -- rounded to even, a carry making the leading digit 1
      local q = 1 << (4 * (13 - prec))
      local r = mi % q mi = mi // q
      if r > q // 2 or (r == q // 2 and mi % 2 == 1) then mi = mi + 1 end
      nd = prec
      if mi >= 16 << (4 * nd) then mi = 1 << (4 * nd) e = e + 4 end -- (0x10.. is 0x1.0.. p+4 more)
    end
    local hx = nd > 0 and format("%0" .. (nd + 1) .. "x", mi) or format("%x", mi)
    local lead, fr = sub(hx, 1, 1), sub(hx, 2)
    if not prec then fr = gsub(fr, "0+$", "") elseif #fr < prec then fr = fr .. string.rep("0", prec - #fr) end
    body = "0x" .. lead .. ((fr ~= "" or find(flags, "#", 1, true)) and "." .. fr or "") .. "p" .. (e < 0 and "-" or "+") .. math.abs(e)
  end
  if up then body = string.upper(body) end
  return sign, body
end
-- the escapes of a printf format (not %b): \NNN octal with up to three digits
local function fmtesc(f)
  if not find(f, "\\", 1, true) then return f end
  local o, i = {}, 1
  while i <= #f do
    local c = sub(f, i, i)
    if c ~= "\\" then o[#o + 1] = c i = i + 1
    else
      local d = sub(f, i + 1, i + 1)
      local m = ({n = "\n", t = "\t", r = "\r", a = "\a", b = "\b", f = "\f", v = "\v", e = "\27", E = "\27", ["\\"] = "\\", ['"'] = '"', ["'"] = "'", ["?"] = "?"})[d]
      if m then o[#o + 1] = m i = i + 2
      elseif match(d, "[0-7]") then local h = match(f, "^[0-7][0-7]?[0-7]?", i + 1) o[#o + 1] = char(tonumber(h, 8) & 255) i = i + 1 + #h
      elseif d == "x" then local h = match(f, "^%x%x?", i + 2) if h then o[#o + 1] = char(tonumber(h, 16)) i = i + 2 + #h else o[#o + 1] = "\\x" i = i + 2 if X.onxmiss then X.onxmiss() end end
      elseif d == "u" or d == "U" then local h = match(f, d == "u" and "^%x%x?%x?%x?" or "^%x%x?%x?%x?%x?%x?%x?%x?", i + 2)
        if h then local n = tonumber(h, 16)
          -- (not ASCII, in a locale without multibyte characters: written back as the escape, bash)
          if n > 127 and R.cur and R.cur.bash and not X.ismb(R.cur) then o[#o + 1] = format(n <= 0xFFFF and "\\u%04X" or "\\U%08X", n)
          else o[#o + 1] = n <= 0x7FFFFFFF and utf8.char(n) or "" end i = i + 2 + #h else o[#o + 1] = "\\" .. d i = i + 2 if X.onumiss then X.onumiss(d) end end
      elseif d == "" then o[#o + 1] = "\\" i = i + 1
      else o[#o + 1] = "\\" .. d i = i + 2 end
    end
  end
  return concat(o)
end
X.fmtesc = fmtesc
-- format one pass; returns text, args used, stop (\c in %b)
local function printf1(S, f, args, ai, bad)
  local o = {}
  local sent = 0 -- (what this pass has sent already: %n counts it)
  local i, n = 1, #f
  local used = 0
  local function nexta() local v = args[ai] if v ~= nil then ai = ai + 1 used = used + 1 end return v end
  while i <= n do
    local p = find(f, "%", i, true)
    if not p then o[#o + 1] = fmtesc(sub(f, i)) break end
    if p > i then o[#o + 1] = fmtesc(sub(f, i, p - 1)) end
    i = p + 1
    if sub(f, i, i) == "%" then o[#o + 1] = "%" i = i + 1
    else
      -- (the lines done so far go out before a conversion that may tell an error, bash)
      if bad.emit and o[1] then local t = concat(o) sent = sent + #t o = {bad.emit(t)} end
      local flags = match(f, "^[-+ #0']*", i) i = i + #flags
      local width = match(f, "^%*", i) and "*" or match(f, "^%d*", i)
      i = i + #width
      -- (a * width or precision past an int: out of range, unless the number itself was already told so)
      local function starnum() local a0 = nexta() local was = bad[1] bad[1] = false local x = pnum(S, a0, bad)
        local told = bad[1] bad[1] = was or told
        if x > 2147483647 or x < -2147483648 then
          if not told then say(S, "printf: " .. a0 .. ": Numerical result out of range") bad[1] = true end
          return nil end
        return x end
      if width == "*" then width = starnum() width = width and tostring(width) or "" end
      local prec, nodig
      if sub(f, i, i) == "." then
        i = i + 1
        prec = match(f, "^%*", i) and "*" or match(f, "^%d*", i)
        i = i + #prec
        if prec == "*" then prec = starnum() prec = prec and prec >= 0 and tostring(prec) or nil
        elseif prec == "" then prec = "0" nodig = true end
      end
      local lm = match(f, "^[hlLjzt]*", i) i = i + #lm
      local c = sub(f, i, i)
      i = i + 1
      -- %ls %lc %S %C: in a multibyte locale width and precision count characters (bash)
      local mbw = (c == "S" or c == "C" or (find(lm, "l", 1, true) and (c == "s" or c == "c"))) and X.ismb(S)
      if c == "S" then c = "s" elseif c == "C" then c = "c" end
      local function mbcut(v, k) local ps, t = X.mbpieces(v), {} for j = 1, math.min(k, #ps) do t[j] = ps[j][1] end return concat(t) end
      -- (' groups digits as LC_NUMERIC says, through C's printf in that locale; none set: dropped)
      local numl = X.numname(S)
      if not numl then flags = gsub(flags, "'", "") end
      local wnum = tointeger(tonumber(width))
      if wnum and wnum < 0 then flags = flags .. "-" width = tostring(-wnum) end
      local spec = "%" .. flags .. width .. (prec and "." .. prec or "")
      -- (%n takes no width or precision: not checked)
      if c ~= "n" and ((tonumber(width) or 0) > 2147483647 or (tonumber(prec) or 0) > 2147483647) then
        say(S, "printf: Value too large for defined data type") bad[2] = true return concat(o), ai, true
      end
      -- Lua's format takes at most two digits of width and precision: longer ones go to C
      -- (and flags Lua's format refuses, which C takes and ignores where they mean nothing: %+x, %#d)
      local function cf(sp, v) if numl or #width > 2 or (prec and #prec > 2) then return (vp.cfmt(sp, v, numl)) end
        local ok, r = pcall(format, sp, v) if ok then return r end return (vp.cfmt(sp, v)) end
      local function pad(v) local w = tointeger(tonumber(width)) or 0 local len = #v
        if w > len then if find(flags, "-", 1, true) then v = v .. string.rep(" ", w - len) else v = string.rep(" ", w - len) .. v end end
        return v end
      if c == "s" or c == "q" or c == "b" or c == "Q" then
        local v = nexta() or ""
        local qf = find(flags, "#", 1, true) and X.quote or X.bquote -- (%#q: in single quotes)
        if c == "q" then v = qf(v)
        -- (%Q: the operand cut to the precision, then quoted; "%.Q", no digits, prints nothing, bash)
        elseif c == "Q" then if nodig then v = "" prec = nil elseif prec then v = qf(sub(v, 1, tointeger(tonumber(prec)))) prec = nil else v = qf(v) end end
        local stop
        if c == "b" then v, stop = X.escapes(v, true) end
        -- width and precision count bytes (as bash's printf does)
        if prec then v = mbw and mbcut(v, tointeger(tonumber(prec))) or sub(v, 1, tointeger(tonumber(prec))) end
        local w = tointeger(tonumber(width)) or 0
        local len = mbw and #X.mbpieces(v) or #v
        if w > len then if find(flags, "-", 1, true) then v = v .. string.rep(" ", w - len) else v = string.rep(" ", w - len) .. v end end
        o[#o + 1] = v
        -- (\c: nothing more is printed, and printf succeeds, an invalid number before it notwithstanding: bash)
        if stop then bad[1] = nil return concat(o), ai, true end
      elseif c == "c" then
        local v = nexta()
        v = (v == nil or v == "") and "\0" or mbw and mbcut(v, 1) or sub(v, 1, 1) -- (an empty or missing operand: its terminating NUL, bash)
        local w = tointeger(tonumber(width)) or 0
        local len = mbw and 1 or #v
        if w > len then if find(flags, "-", 1, true) then v = v .. string.rep(" ", w - len) else v = string.rep(" ", w - len) .. v end end
        o[#o + 1] = v
      elseif c == "d" or c == "i" then o[#o + 1] = cf(spec .. "d", pnum(S, nexta(), bad))
      elseif c == "u" then
        o[#o + 1] = vp.cfmt(spec .. "u", pnum(S, nexta(), bad, true), numl)
      elseif c == "o" or c == "x" or c == "X" then o[#o + 1] = cf(spec .. c, pnum(S, nexta(), bad, true))
      elseif c == "a" or c == "A" then
        local sign, body = hexfloat(pfloat(S, nexta(), bad), tointeger(tonumber(prec)), c == "A", flags)
        local w = tointeger(tonumber(width)) or 0
        local fill = w - #sign - #body
        if fill > 0 and find(flags, "-", 1, true) then body = body .. string.rep(" ", fill)
        elseif fill > 0 and find(flags, "0", 1, true) and match(body, "^0[xX]") then body = sub(body, 1, 2) .. string.rep("0", fill) .. sub(body, 3)
        elseif fill > 0 then sign = string.rep(" ", fill) .. sign end
        o[#o + 1] = sign .. body
      elseif c == "n" then -- the bytes this pass has written, into the variable the argument names
        local nm = nexta()
        -- (an empty name: nothing; one not a name ends printf, status 1)
        if nm ~= nil and nm ~= "" then
          if not match(nm, "^[%a_][%w_]*$") then say(S, "printf: `" .. nm .. "': not a valid identifier") bad[1] = true bad[2] = true return concat(o), ai, true
          else local ok, err = pcall(X.assign, S, nm, nil, false, tostring(sent + #concat(o)))
            if not ok and type(err) ~= "table" then error(err, 0) end end -- (a readonly one: told, and printf goes on)
        end
      elseif c == "e" or c == "E" or c == "f" or c == "F" or c == "g" or c == "G" then
        local a1 = nexta()
        local v, text, inv = pfloat(S, a1, bad)
        local up = c == "F" if up then c = "f" end
        -- (a number as written: read and formatted as a long double, as bash does; out of range told, status 1)
        local r
        -- (posix mode: read as a double, strtod; one beyond its range, or too small for a normal one, told)
        if text and S.opts.posix then r = cf(spec .. c, v)
          local hx = match(text, "^[+-]?0[xX]") local m = hx and match(sub(text, #hx + 1), "^[^pP]*") or match(text, "^[^eE]*")
          local a = math.abs(v)
          if not inv and (a == math.huge or a < 2.2250738585072014e-308 and find(m, hx and "[1-9a-fA-F]" or "[1-9]")) then say(S, "printf: " .. a1 .. ": Numerical result out of range") bad[1] = true end
        elseif text then local er r, er = vp.ldfmt(spec .. c, text, numl) if er and not inv then say(S, "printf: " .. a1 .. ": Numerical result out of range") bad[1] = true end
        else r = cf(spec .. c, v) end
        o[#o + 1] = up and string.upper(r) or r
      elseif c == "(" then
        -- (the format ends at the ")" that balances its "(", which must be followed by T: else a warning naming the
        -- character after it, NUL when there is none, and the directive is written as it is)
        local e do local d = 1 for j = i, #f do local ch = sub(f, j, j) if ch == "(" then d = d + 1 elseif ch == ")" then d = d - 1 if d == 0 then e = j break end end end end
        if not e or sub(f, e + 1, e + 1) ~= "T" then
          say(S, "printf: warning: `" .. (e and sub(f, e + 1, e + 1) ~= "" and sub(f, e + 1, e + 1) or "\0") .. "': invalid time format specification")
          o[#o + 1] = spec .. "("
        else
          local tf = sub(f, i, e - 1) i = e + 2
          local v = nexta()
          local t
          -- (-1 now, -2 when the shell started, by value: -01 too; an invalid number told, its leading digits used)
          local tn = v ~= nil and pnum(S, v, bad)
          if v == nil or tn == -1 then t = os.time() elseif tn == -2 then t = os.time() - math.floor(vp.now() - (S.t0 or 0))
          else t = tn end
          -- the zone: the script's exported TZ (a prefix assignment included), when it is not the process's
          local zr = S.vars.TZ local zv = zr and zr.x and zr.v ~= nil and tostring(zr.v) or nil
          local zone if zv ~= os.getenv("TZ") then zone = zv or false end
          -- names and %c/%x/%X in the script's LC_TIME (bash follows LC_ALL, LC_TIME, LANG as it assigns them)
          local function lv(n) local r = S.vars[n] return r and r.v ~= nil and r.v ~= "" and tostring(r.v) or nil end
          local loc = lv("LC_ALL") or lv("LC_TIME") or lv("LANG")
          local s = vp.strftime(tf == "" and "%X" or tf, tointeger(t) or 0, zone, loc)
          if #s >= 128 then s = "" end -- (bash: a time that does not fit its 128-byte buffer comes out empty)
          if prec then s = sub(s, 1, tointeger(tonumber(prec))) end
          o[#o + 1] = pad(s)
        end
      elseif c == "" then
        say(S, "printf: `" .. sub(f, p) .. "': missing format character")
        bad[2] = true
        return concat(o), ai, true
      else
        say(S, "printf: `" .. c .. "': invalid format character")
        bad[2] = true
        return concat(o), ai, true
      end
    end
  end
  return concat(o), ai, false, used
end
local printf0
-- (printf: a \x with no hex digit after it, in the format or a %b argument, is told; the status stays)
BB.printf = function(S, a)
  local prev = X.onxmiss -- (a printf run within this one, through %n's subscript: its own, then this one's again)
  X.onxmiss = function() say(S, "printf: missing hex digit for \\x") end
  local prevu = X.onumiss
  X.onumiss = function(d) say(S, "printf: missing unicode digit for \\" .. d) end
  local r = table.pack(pcall(printf0, S, a))
  X.onxmiss = prev X.onumiss = prevu
  if not r[1] then error(r[2], 0) end
  return table.unpack(r, 2, r.n)
end
printf0 = function(S, a)
  local i = 2
  local var
  while a[i] do
    local x = a[i]
    if x == "--" then i = i + 1 break end
    if x == "-v" then var = a[i + 1] i = i + 2
      if not var then return usage(S, "printf", "-v: option requires an argument") end
    elseif sub(x, 1, 2) == "-v" then var = sub(x, 3) i = i + 1
    elseif match(x, "^%-.") and x ~= "--help" then
      say(S, "printf: " .. sub(x, 1, 2) .. ": invalid option") vp.write(2, "printf: usage: printf [-v var] format [arguments]\n") return 2
    else break end
    if not X.lvname(var) then say(S, "printf: `" .. var .. "': not a valid identifier") return 2 end
  end
  local f = a[i]
  if not f then vp.write(2, "printf: usage: printf [-v var] format [arguments]\n") return 2 end
  local args = table.move(a, i + 1, #a, 1, {})
  local bad = {}
  local o = {}
  local ai = 1
  local wok, we, wno = true
  -- (the output goes as bash's stdio sends it: up to the last newline after each pass, the rest at the end, so
  -- an error told on a later pass comes after the lines before it)
  -- (what is pending is kept in pieces, and 64 KiB of it without a newline is written: one long line was quadratic)
  local pend, plen = {}, 0
  local function emit(t) if wok and t ~= "" then
      local nl = match(t, "^.*\n()")
      if nl then pend[#pend + 1] = sub(t, 1, nl - 1) wok, we, wno = vp.write(1, concat(pend)) pend, plen = {}, 0 t = sub(t, nl) end
      if t ~= "" then pend[#pend + 1] = t plen = plen + #t
        if wok and plen >= 65536 then wok, we, wno = vp.write(1, concat(pend)) pend, plen = {}, 0 end end
    end end
  -- (within a pass too: emit takes what is done, keeps the part after its last newline, gives back nothing)
  if not var then bad.emit = function(t) emit(t) return "" end end
  while true do
    local t, nai, stop, used = printf1(S, f, args, ai, bad)
    if var then o[#o + 1] = t else emit(t) end
    if stop or bad[2] or not wok then break end
    if nai == ai or nai > #args then break end
    ai = nai
  end
  if wok and #pend > 0 then wok, we, wno = vp.write(1, concat(pend)) end
  local text = concat(o)
  if var then
    text = match(text, "^[^%z]*") -- (a variable's value ends at a NUL, bash)
    local n, ix = match(var, "^([%a_][%w_]*)%[(.*)%]$")
    if X.noasg(S, n or var) then return 1 end
    if n and (ix == "@" or ix == "*") and not (S.vars[X.deref(S, n)] or {}).A then say(S, var .. ": bad array subscript") return 1 end -- (an associative array's @ is a key)
    -- (array_expand_once: the subscript as written; one with no quoting or expansion in it is the key, its bytes its own)
    if n then local k = X.aindex(S, n, ix, nil, not S.shopt.array_expand_once, not find(ix, "[$`'\"\\]"))
      if k == "" and (S.vars[X.deref(S, n)] or {}).A then say(S, var .. ": bad array subscript") return 1 end
      X.assignel(S, n, var, k, false, text) else X.assign(S, var, nil, false, text) end
  elseif not wok then return X.wfail(S, "printf", we, wno) end
  return (bad[1] or bad[2]) and 1 or 0
end

-- read, mapfile ---------------------------------------------------------------------------------
-- a trapped signal while waiting: its trap runs, then the wait goes on (bash)
-- (posix mode: a trapped signal ends the read once its trap ran, "trap": status 128 + its number)
local function intr(S) S.lasttrap = nil R.checksig(S) return S.opts.posix and S.lasttrap end
local function readbyte(S, fd, timeout)
  local dl = timeout and vp.now() + timeout
  while true do
    if dl then
      local r, _, no = vp.poll({{fd = fd}}, math.floor(math.min(math.max(0, dl - vp.now()) * 1000, 2147483647)))
      if not r and no == 4 then if intr(S) then return nil, "trap" end goto again end
      if not r or not r[1] then return nil, "timeout" end
    end
    do local c, e, no = vp.read(fd, 1)
      if c or no ~= 4 then return c, e end
      if intr(S) then return nil, "trap" end end
    ::again::
  end
end
-- split a line into n fields by IFS (the last takes the rest); protected: positions escaped by a backslash
-- an IFS value's characters: whitespace (ws) and others, and a pattern class of their single bytes (false: none);
-- by the value and whether characters are multibyte (a function of those two only)
local IFSC, nifsc = {[true] = {}, [false] = {}}, 0
local function ifsclass(ifs, mbm)
  local c = IFSC[mbm][ifs] if c then return c[1], c[2], c[3], c[4] end
  local ws, other = {}, {}
  do local k = 1 while k <= #ifs do local c = R.chat(mbm, ifs, k) if find(" \t\n\r\v\f", c, 1, true) then ws[c] = true else other[c] = true end k = k + #c end end
  local t = {}
  for c in pairs(ws) do t[#t + 1] = c end for c in pairs(other) do if #c == 1 then t[#t + 1] = c end end
  for k, c in ipairs(t) do if not match(c, "%w") then t[k] = "%" .. c end end
  sort(t)
  local cls = #t > 0 and "[" .. concat(t) .. "]" or false
  local wide = false for c in pairs(other) do if #c > 1 then wide = true end end
  if nifsc >= 64 then IFSC, nifsc = {[true] = {}, [false] = {}}, 0 end
  IFSC[mbm][ifs] = {ws, other, cls, wide} nifsc = nifsc + 1
  return ws, other, cls, wide
end
local function ifssplit(S, s, n, prot)
  local ifs = scalar(S, "IFS")
  if ifs == nil then ifs = " \t\n" end
  if ifs == "" then return s == "" and {} or {s} end -- (no delimiters: the line is the one field)
  local mbm = X.ismb(S) and true or false
  local ws, other, cls, wide = ifsclass(ifs, mbm)
  -- a delimiter of several bytes (a multibyte character): each of its bytes maps to where it starts (dstart)
  local dstart = {}
  if wide then local k = 1 while k <= #s do local c = R.chat(true, s, k)
    if #c > 1 and other[c] and not (prot and prot[k]) then for j = k, k + #c - 1 do dstart[j] = k end end k = k + #c end end
  local function isws(i) return ws[sub(s, i, i)] and not (prot and prot[i]) end
  local function isd(i) if dstart[i] then return true end local c = sub(s, i, i) return (ws[c] or other[c]) and not (prot and prot[i]) end
  local function dlen(i) local k = dstart[i] if not k then return 1 end local e = k while dstart[e + 1] == k do e = e + 1 end return e - i + 1 end
  local fields = {}
  local i, L = 1, #s
  -- nextd(j): the first delimiter at j or after it (L + 1: none); with no position protected and no delimiter of
  -- several bytes, found by a pattern of IFS's bytes instead of byte by byte
  local dcls
  if not (prot and next(prot)) and not next(dstart) then dcls = cls end
  local function nextd(j)
    if dcls ~= nil then return dcls and find(s, dcls, j) or L + 1 end
    while j <= L and not isd(j) do j = j + 1 end return j end
  -- (ib: where the rest starts past blanks only, a space, tab or newline: the last name's when its rest still has a
  -- delimiter in it, so whitespace of IFS's not a blank, \r, stays there, bash)
  local function isbl(j) return isws(j) and find(" \t\n", sub(s, j, j), 1, true) end
  local ib = i while ib <= L and isbl(ib) do ib = ib + 1 end
  while i <= L and isws(i) do i = i + 1 end
  while i <= L do
    if n and #fields == n - 1 then
      -- the rest, with trailing IFS whitespace removed
      local e = L
      while e >= i and isws(e) do e = e - 1 end
      -- (whitespace stripped there that is not a blank or a newline, \r: the delimiter it uncovers stays, bash)
      local odd = find(sub(s, e + 1, L), "[^ \t\n]")
      local eu = e
      do local multi = nextd(i) <= e
        if multi then while e >= i and ws[sub(s, e, e)] do e = e - 1 end end end
      -- a single trailing non-whitespace delimiter (and the whitespace before it) is removed too
      -- (only when it is the one delimiter left: the rest is then a single field)
      -- (not one that escaped whitespace stripped after it uncovers, bash)
      if e == eu and not odd and e >= i and isd(e) and not isws(e) then
        local k = (dstart[e] or e) - 1
        while k >= i and isws(k) do k = k - 1 end -- the whitespace that belongs to that delimiter
        if nextd(i) > k then e = k end
      end
      if nextd(i) <= e then i = ib end
      fields[#fields + 1] = {i, e}
      i = L + 1 break
    end
    local a = i
    i = nextd(i)
    fields[#fields + 1] = {a, i - 1}
    -- skip one delimiter with surrounding whitespace
    while i <= L and isws(i) do i = i + 1 end
    ib = i
    if i <= L and isd(i) and not isws(i) then i = i + dlen(i) ib = i while ib <= L and isbl(ib) do ib = ib + 1 end while i <= L and isws(i) do i = i + 1 end end -- a final delimiter ends the last field
  end
  local o = {}
  for k, f in ipairs(fields) do o[k] = sub(s, f[1], f[2]) end
  return o
end
X.ifssplit = ifssplit
-- an indexed array read or mapfile fills, through a name reference: one to an element, an associative array or a
-- readonly one is refused (true), the dynamic ones too
-- a name a reference may have: a variable's, or an element's whose subscript (not empty) closes at its end
function X.refname(v)
  if isname(v) then return true end
  local nm = match(v, "^[%a_][%w_]*%[") if not nm then return false end
  local d, i = 0, #nm
  while i <= #v do local c = sub(v, i, i)
    if c == "[" then d = d + 1 elseif c == "]" then d = d - 1 if d == 0 then return i == #v and i > #nm + 1 end end
    i = i + 1 end
  return false
end
function X.arrtarget(S, bn, n)
  if find(n, "[", 1, true) then say(S, bn .. ": `" .. n .. "': not a valid identifier") return true end
  local r = S.vars[n]
  if r and r.A or not r and X.DYNAA[n] and not (S.undyn and S.undyn[n]) then say(S, bn .. ": " .. n .. ": not an indexed array") return true end
  if r and r.ro or not r and X.RODYN[n] and not (S.undyn and S.undyn[n]) then X.rosay(S, n) return true end
  if X.noasg(S, n) then return true end
end
BB.read = function(S, a)
  local i = 2
  local raw, arr, delim, prompt, nchars, exact, timeout, fd, silent = false, nil, "\n", nil, nil, false, nil, 0, false
  while a[i] and sub(a[i], 1, 1) == "-" and a[i] ~= "-" do
    if a[i] == "--" then i = i + 1 break end
    local s = a[i]
    local j = 2
    while j <= #s do
      local c = sub(s, j, j)
      local function arg() local v = sub(s, j + 1) if v == "" then i = i + 1 v = a[i] end j = #s return v end
      if find("adinNptu", c, 1, true) and j == #s and a[i + 1] == nil then return usage(S, "read", "-" .. c .. ": option requires an argument") end
      if c == "r" then raw = true elseif c == "s" then silent = true elseif c == "e" or c == "E" then -- (line editing: none here)
      elseif c == "a" then arr = arg() elseif c == "d" then delim = arg() delim = sub(delim, 1, 1) if delim == "" then delim = "\0" end
      elseif c == "p" then prompt = arg() elseif c == "i" then arg()
      elseif c == "n" or c == "N" then -- (a count from 0 to INT_MAX)
        local v = arg() or "" nchars = (match(v, "^%s*%+?%d+%s*$") or match(v, "^%s*%-0+%s*$")) and tointeger(tonumber(v)) nchars = nchars and math.abs(nchars) exact = exact or c == "N"
        if not nchars or nchars > 2147483647 then say(S, "read: " .. v .. ": " .. (match(v, "^0x") and "invalid hex number" or "invalid number")) return 1 end
      elseif c == "t" then local t = arg() local sg, ds = match(tostring(t), "^([+-]?)([%d.]*)$") if ds and find(ds, "%..*%.") then ds = nil end
        timeout = ds and (tonumber(ds) or (match(ds, "^%.?$") and 0)) or nil
        if timeout and sg == "-" and timeout > 0 then timeout = nil end
        if not timeout then say(S, "read: " .. tostring(t) .. ": invalid timeout specification") return 1 end
        timeout = math.floor(timeout * 1e6 + 1e-6) / 1e6 -- (bash keeps microseconds: less than one is -t 0)
      elseif c == "u" then local u = arg() fd = X.fdarg(u) if not fd then say(S, "read: " .. tostring(u) .. ": invalid file descriptor specification") return 1 end
        -- (each -u is checked as it comes, bash)
        if not vp.dup2(fd, fd) then say(S, "read: " .. fd .. ": invalid file descriptor: Bad file descriptor") return 1 end
      else say(S, "read: -" .. c .. ": invalid option") vp.write(2, "read: usage: read [-rs] [-a array] [-d delim] [-n nchars] [-N nchars] [-p prompt] [-t timeout] [-u fd] [name ...]\n") return 2 end
      j = j + 1
    end
    i = i + 1
  end
  local names = table.move(a, i, #a, 1, {})
  -- (a name is looked at when it is given its value: those before it are assigned)
  -- (a name or an array element, the subscript's brackets balanced and the last character the closing one)
  local function badname(n) if not X.lvname(n) then say(S, "read: `" .. n .. "': not a valid identifier") return true end end
  -- a name given its value: an element through its subscript, a readonly variable refused (true: stop)
  local rost
  -- (any name that cannot take its value: status 1 for the last name, 2 for another or REPLY by default, bash)
  local function put(n, v, last)
    local function fail() rost = last and 1 or 2 return true end
    local nn, ix = match(n, "^([%a_][%w_]*)%[(.*)%]$")
    if X.noasg(S, nn or n) then return fail() end
    if nn then
      if (ix == "*" or ix == "@") and not (S.vars[X.deref(S, nn)] or {}).A then say(S, n .. ": bad array subscript") return fail() end
      local k = X.aindex(S, nn, ix, nil, not S.shopt.array_expand_once, not find(ix, "[$`'\"\\]"))
      if k == "" and (S.vars[X.deref(S, nn)] or {}).A then say(S, n .. ": bad array subscript") return fail() end
      local ok, e = pcall(X.assignel, S, nn, n, k, false, v)
      if not ok then if type(e) == "table" and e.ro then return fail() end error(e, 0) end
      return end
    local r = S.vars[n]
    if r and r.ro and not r.n then X.rosay(S, n) return fail() end
    local ok, e = pcall(X.assign, S, n, nil, false, v)
    if not ok then if type(e) == "table" and e.ro then return fail() end error(e, 0) end
  end
  -- (no -t: TMOUT, a number above 0, is the timeout)
  if timeout == nil then local tm = R.get(S, "TMOUT") local v = tm and match(tm, "^%+?[%d.]*$") and not find(tm, "%..*%.") and tonumber((gsub(tm, "^%+", "")))
    if v then v = math.floor(v * 1e6 + 1e-6) / 1e6 end if v and v > 0 then timeout = v end end
  -- (-t 0: whether input is there, before any name is looked at)
  if timeout == 0 then
    local r = vp.poll({{fd = fd}}, 0)
    return (r and r[1]) and 0 or 1
  end
  -- Positive timeouts apply only to input other than regular files.
  if timeout then
    local st = require("dfs").fstat(fd)
    if st and st.type == "f" then timeout = nil end
  end
  if names[1] and badname(names[1]) then return 1 end
  if prompt and vp.isatty(fd) then vp.write(2, prompt) end
  local deadline = timeout and vp.now() + timeout
  local nread = 0
  local buf, prot = {}, {}
  local got_delim = false
  local count = 0
  local st = 0
  -- -n/-N in a UTF-8 locale count characters: the bytes that go on one are read with it (one that does not ends
  -- it and is part of it, as bash takes it; the delimiter is taken next)
  local mbm, pend = nchars and X.mb(S), nil
  -- from a terminal: -s reads without echo, -n/-N/-d a character at a time (bash); the modes are put back however
  -- the read ends (a trap's exit too)
  local ttys = (silent or nchars or delim ~= "\n") and vp.isatty(fd) and require("dtty").readmode(fd, not silent, not (nchars or delim ~= "\n")) or nil
  local function rest(c, left, protect)
    local b = string.byte(c) local need = (b >= 0xF0 and b <= 0xF4) and 3 or (b >= 0xE0 and b < 0xF0) and 2 or (b >= 0xC2 and b < 0xE0) and 1 or 0
    for _ = 1, need do local d = readbyte(S, fd, left) if d == nil or d == "" then break end
      if d == delim and not exact then pend = d break end
      local x = string.byte(d) if x < 0x80 or x > 0xBF then buf[#buf + 1] = d if protect then prot[#buf] = true end break end
      buf[#buf + 1] = d if protect then prot[#buf] = true end end
  end
  -- a whole line to the delimiter (no deadline, -n, -N, nor a terminal's modes): vp.readdelim reads it, in blocks from a
  -- regular file (the offset put back after the delimiter, as bash does) and byte by byte from anything else
  local whole = not deadline and not nchars and not ttys
  local okl, rv = pcall(function()
  while whole do
    local t, how, why, no = vp.readdelim(fd, delim, not raw)
    if how == nil and no == 4 then
      -- (a trapped signal: its trap runs and the reading goes on; posix mode ends it, nothing assigned)
      if intr(S) then return 128 + (tointeger(S.lasttrap) or 0) end
      buf[#buf + 1] = t
    elseif how == nil then
      if why and why ~= "" then say(S, (S.selread and "" or "read: ") .. fd .. ": read error: " .. tostring(why)) return 1 end
      st = 1 break
    else
      buf[#buf + 1] = t
      if how then got_delim = true else st = 1 end
      break
    end
  end
  if whole then
    local t = concat(buf) buf = {}
    if raw or not find(t, "\\", 1, true) then
      buf[1] = find(t, "\0", 1, true) and gsub(t, "%z", "") or t
    else
      -- (a NUL byte is dropped; a backslash protects the byte after it, a newline after it and a NUL after it go with
      -- it, one at the end of input is dropped)
      local n, i = 0, 1
      while true do
        local b = find(t, "\\", i, true)
        local seg = sub(t, i, b and b - 1 or -1)
        if find(seg, "\0", 1, true) then seg = gsub(seg, "%z", "") end
        buf[#buf + 1] = seg n = n + #seg
        if not b then break end
        local d = sub(t, b + 1, b + 1)
        if d ~= "" and d ~= "\0" and d ~= "\n" then buf[#buf + 1] = d n = n + 1 prot[n] = true end
        i = b + 2
      end
    end
    return
  end
  while true do
    -- (-n0 or -N0: nothing is read, but a closed descriptor still fails, the name emptied, bash)
    if nchars and count >= nchars then if nchars == 0 and not vp.dup2(fd, fd) then st = 1 end break end
    local left = deadline and math.max(0, deadline - vp.now())
    -- (input that keeps coming does not keep it from timing out; that is looked at every 1024 bytes, so input
    -- that is there already is read as a whole first, as bash's buffered read takes it)
    nread = nread + 1
    if left == 0 and not pend and nread % 1024 == 0 then st = 142 break end
    local c, why
    if pend then c = pend pend = nil else c, why = readbyte(S, fd, left) end
    if why == "timeout" then st = 142 break end
    if why == "trap" then return 128 + (tointeger(S.lasttrap) or 0) end -- (nothing is assigned)
    if c == nil then
      -- (a closed descriptor given by -u was told as an option; the standard input closed is a read error, bash)
      if why and why ~= "" then say(S, (S.selread and "" or "read: ") .. fd .. ": read error: " .. tostring(why)) return 1 end
      R.checksig(S)
      st = 1 break end
    if c == "" then st = 1 break end
    if not exact and c == delim and (raw or c ~= "\\") then got_delim = true break end -- (-d '\\': the backslash escapes first)
    if c == "\0" then goto nextc end -- a NUL byte is dropped
    if c == "\\" and not raw then
      local d, why2 = readbyte(S, fd, left)
      if why2 == "timeout" then st = 142 break end
      if why2 == "trap" then return 128 + (tointeger(S.lasttrap) or 0) end
      -- (a backslash at the end of input: no line was ended)
      if d == nil or d == "" then st = 1 break end
      if d == "\0" then goto nextc end -- (a NUL after it is dropped and takes the escape with it, bash)
      if d == "\n" then -- a line continuation (with any delimiter)
      else buf[#buf + 1] = d prot[#buf] = true count = count + 1 if mbm then rest(d, left, true) end end
    else
      buf[#buf + 1] = c count = count + 1
      if mbm then rest(c, left) end
    end
    ::nextc::
  end
  end)
  if ttys then require("dtty").setmode(fd, ttys) end
  if not okl then error(rv, 0) end
  if rv then return rv end
  local line = concat(buf)
  -- (-a's name is looked at once the line is read, bash)
  if arr and not isname(arr) then say(S, "read: `" .. arr .. "': not a valid identifier") return 1 end
  -- protected positions are by byte; buf holds single bytes
  if exact then -- (the whole text to the first name or the array's only element; the other names emptied)
    if arr then
      do local d, dix = X.deref(S, arr) if dix then arr = d .. "[" .. dix .. "]" elseif d ~= "\0" then arr = d end end
      if X.arrtarget(S, "read", arr) then return 1 end
      X.setarr(S, arr, false, function() return line == "" and {} or {line} end) return st
    end
    if put(names[1] or "REPLY", line, #names == 1) then return rost or 1 end
    for k = 2, #names do if badname(names[k]) or put(names[k], "", k == #names) then return rost or 1 end end
    return st
  end
  if arr then
    local f = ifssplit(S, line, nil, prot)
    do local d, dix = X.deref(S, arr) if dix then arr = d .. "[" .. dix .. "]" elseif d ~= "\0" then arr = d end end
    if X.arrtarget(S, "read", arr) then return 1 end
    X.setarr(S, arr, false, function() return f end)
    return st
  end
  if #names == 0 then if put("REPLY", line, false) then return rost or 1 end return st end
  local f = ifssplit(S, line, #names, prot)
  for k, n in ipairs(names) do
    if badname(n) or put(n, f[k] or "", k == #names) then return rost or 1 end
  end
  return st
end

-- a builtin's options as bash's getopt reads them: letters grouped, an option's argument attached or the next
-- word, -- ends them, a lone - is no option. spec: the letters, each taking an argument followed by ":".
-- Returns the options in order ({letter, argument}) and the index of the first operand, or nil and the status
function X.getopt(S, a, i, spec, usage, each)
  local o = {}
  while a[i] and sub(a[i], 1, 1) == "-" and #a[i] > 1 do
    local w = a[i]
    if w == "--" then i = i + 1 break end
    local k = 2
    while k <= #w do
      local c = sub(w, k, k)
      local at = find(spec, c, 1, true)
      if not at or c == ":" then say(S, a[1] .. ": -" .. c .. ": invalid option") if usage then vp.write(2, a[1] .. ": usage: " .. usage .. "\n") end return nil, 2 end
      if sub(spec, at + 1, at + 1) == ":" then
        local v = sub(w, k + 1)
        if v == "" then i = i + 1 v = a[i]
          if v == nil then say(S, a[1] .. ": -" .. c .. ": option requires an argument") if usage then vp.write(2, a[1] .. ": usage: " .. usage .. "\n") end return nil, 2 end end
        o[#o + 1] = {c, v} if each then local st = each(c, v) if st then return nil, st end end break
      end
      o[#o + 1] = {c} if each then local st = each(c) if st then return nil, st end end k = k + 1
    end
    i = i + 1
  end
  return o, i
end
local MFUSAGE = "mapfile [-d delim] [-n count] [-O origin] [-s count] [-t] [-u fd] [-C callback] [-c quantum] [array]"
BB.mapfile = function(S, a)
  local delim, count, origin, skip, trim, fd = "\n", 0, 0, 0, false, 0
  local cb, quantum, haveO = nil, 5000, false
  -- (each option is taken as it comes: a bad value stops before a later bad option is seen, bash)
  local function opt1(c, v)
    if c == "d" then delim = sub(v, 1, 1)
    -- (a count, an origin or a number to skip: a decimal number, not negative: -0 is 0; at most 2^32 - 1)
    elseif c == "n" or c == "s" or c == "O" then
      local x = match(v, "^%s*[+-]?%d+%s*$") and tointeger(tonumber(v))
      if not x or x < 0 or x > 4294967295 then say(S, a[1] .. ": " .. v .. ": " .. (c == "O" and "invalid array origin" or "invalid line count")) return 1 end
      if c == "n" then count = x elseif c == "s" then skip = x else origin = x haveO = true end
    elseif c == "t" then trim = true
    elseif c == "u" then fd = X.fdarg(v)
      if not fd then say(S, a[1] .. ": " .. v .. ": invalid file descriptor specification") return 1 end
      if not vp.dup2(fd, fd) then say(S, a[1] .. ": " .. fd .. ": invalid file descriptor: Bad file descriptor") return 1 end
    elseif c == "C" then cb = v
    elseif c == "c" then quantum = match(v, "^%s*%+?%d+%s*$") and tointeger(tonumber(v)) if not quantum or quantum <= 0 or quantum > 4294967295 then say(S, a[1] .. ": " .. v .. ": invalid callback quantum") return 1 end end
  end
  local opts, i = X.getopt(S, a, 2, "d:n:O:s:tu:C:c:", MFUSAGE:gsub("^mapfile", a[1]), opt1)
  if not opts then return i end
  if a[i] == "" then say(S, a[1] .. ": empty array variable name") return 2 end
  local name = a[i] or "MAPFILE"
  if not isname(name) then say(S, a[1] .. ": `" .. name .. "': not a valid identifier") return 1 end
  do local d, dix = X.deref(S, name) if dix then name = d .. "[" .. dix .. "]" elseif d ~= "\0" then name = d end end -- (through a name reference)
  if X.arrtarget(S, a[1], name) then return 1 end -- (before any input is read)
  local d = delim == "" and "\0" or delim
  -- A callback may read the same descriptor. With a count, read ahead only
  -- on regular files where we can return the unused part of the last block.
  local st = not cb and count > 0 and require("dfs").fstat(fd)
  local blocks = not cb and (count == 0 or st and st.type == "f" and vp.seek(fd, 0, "cur"))
  local buf, bp, eof = "", 1, false
  local r = S.vars[name]
  if r and r.ro then X.rosay(S, name) return 1 end
  if X.noasg(S, name) then return 1 end
  if r and r.A then say(S, a[1] .. ": " .. name .. ": not an indexed array") return 1 end
  if not r then r = {a = {}} S.vars[name] = r end
  if r.n and (r.v == nil or r.v == "") then say(S, "warning: " .. name .. ": removing nameref attribute") r.n = nil r.v = nil end -- (no target: an array now, bash)
  if not r.a then r.a = {[0] = r.v} r.v = nil end -- (a scalar becomes element 0)
  if not haveO then r.a = {} end
  r.decl = nil
  local k = origin
  local taken = 0
  local j = 0
  local function nextline()
    if blocks then
      while true do
        local e = find(buf, d, bp, true)
        if e then
          local l = sub(buf, bp, trim and e - 1 or e)
          bp = e + 1 j = j + 1
          if count > 0 and j == count + skip and e < #buf and not vp.seek(fd, e - #buf, "cur") then
            say(S, a[1] .. ": cannot restore file position")
            return nil, 1
          end
          return l
        end
        if eof then if bp > #buf then return nil end local l = sub(buf, bp) bp = #buf + 1 j = j + 1 return l end
        local c, _, no = vp.read(fd, 65536)
        if c and c ~= "" then buf = sub(buf, bp) .. c bp = 1
        elseif not c and no == 4 then R.checksig(S)
        else eof = true end
      end
    end
    local t = {}
    while true do local c, _, no = vp.read(fd, 1) if not c and no == 4 then R.checksig(S) else if not c or c == "" then break end t[#t + 1] = c if c == d then break end end end
    if #t == 0 then return nil end
    j = j + 1
    local l = concat(t) if trim and sub(l, -1) == d then l = sub(l, 1, -2) end
    return l
  end
  while count == 0 or taken < count do
    local l, err = nextline()
    if err then return err end
    if l == nil then break end
    if j > skip then
      -- -C: evaluated every quantum elements, before the element is assigned, with its index and value appended
      -- (set -e holds there even when mapfile is tested, bash)
      -- (break or continue there: the jump is made once mapfile is done, the callback no more run, bash)
      if cb and not S.pendjump and (taken + 1) % quantum == 0 then
        local ok, e = pcall(X.noexempt, S, BB.eval, S, {"eval", "--", cb .. " " .. k .. " " .. X.quote(l)})
        if not ok then if type(e) == "table" and (e.k == "break" or e.k == "cont") then S.pendjump = e else error(e, 0) end end
        -- (the array as the callback left it: unset, it is made again; readonly, the rest is refused)
        r = S.vars[name] if not r then r = {a = {}} S.vars[name] = r end
        if r.ro then X.rosay(S, name) return 1 end
        if not r.a and not r.A then r.a = {[0] = r.v} r.v = nil end
        if r.A then say(S, a[1] .. ": " .. name .. ": not an indexed array") return 1 end
      end
      local nul = find(l, "\0", 1, true)
      X.AMAX[r.a] = nil X.aput(r.a, k, X.attrval(S, r, nul and sub(l, 1, nul - 1) or l))
      k = (k + 1) & 0xFFFFFFFF taken = taken + 1
    end
  end
  r.v = nil
  return 0
end
BB.readarray = BB.mapfile

-- declarations -------------------------------------------------------------------------------------
local function curframe(S) return S.frames[#S.frames] end
-- make n local to the current function (dynamic scope: the old record comes back at return)
local function mklocal(S, n)
  local fr = curframe(S)
  if fr[n] == nil then
    -- (a local PATH empties the command hash, as an assignment to it does)
    if n == "PATH" then S.hashed = nil end
    local o = S.vars[n]
    local t = o and o.tmp
    if t and t.fn and t.depth + 1 == S.depth and t.sv[n] ~= nil then
      fr[n] = t.sv[n] t.sv[n] = nil o.tmp = nil return true
    end
    -- a temporary assignment of a command around this one (eval, source, a calling function): the local starts
    -- with its value. One made in this function (v=t eval 'local v') is undone with it: the function's return
    -- gives back what was there before it, never the temporary value
    if t and t.keep and t.depth == S.depth then return false end -- (posix mode: one that stays is the variable itself)
    -- (one given to this declaration itself: the local takes it over, exported as it is; its end gives back nothing
    -- then, bash)
    if t and t.sv[n] ~= nil and t.depth == S.depth and (t.cmd == "local" or t.cmd == "declare" or t.cmd == "typeset") then
      fr[n] = t.sv[n] or false t.sv[n] = nil
      S.vars[n] = {v = o.v, x = o.x} return true
    end
    -- (exported as the temporary one is, bash)
    if t and t.sv[n] ~= nil then
      fr[n] = t.depth == S.depth and (t.sv[n] or false) or o
      S.vars[n] = {v = o.v, x = o.x} return true
    end
    fr[n] = S.vars[n] or false
    -- a fresh unset variable; an exported one stays exported (its local value goes to children)
    S.vars[n] = {decl = true}
    if o and o.x then S.vars[n].x = true end
    -- (an unset POSIXLY_CORRECT: posix mode off while it lasts, bash)
    if n == "POSIXLY_CORRECT" then X.posixsync(S) end
    return true
  end
  -- local again under a temporary assignment made in this function: a local of its own then (unset leaves it
  -- unset; the temporary assignment's end gives back the one before)
  local o = S.vars[n] local t = o and o.tmp
  if t and t.depth == S.depth and t.sv[n] ~= nil then S.vars[n] = {v = o.v} end
  return false
end
-- kind: export or readonly listing: in posix mode an export or readonly command
local function printvar(S, n, r, kind)
  if kind and S.opts.posix then -- (only an array's -a or -A is kept)
    local f = X.declform(S, n, r) local fl, rest = match(f, "^declare (%S+) (.*)$")
    local ar = fl and match(fl, "[aA]")
    out(kind .. " " .. (ar and "-" .. ar .. " " or "") .. (rest or f) .. "\n") return end
  out(X.declform(S, n, r) .. "\n")
end
local DECLF = {c = true, a = true, A = true, i = true, l = true, u = true, r = true, x = true, t = true, n = true, g = true, f = true, F = true, p = true, I = true}
local function declare(S, a, kind)
  local name = a[1]
  local on, off = {}, {}
  if kind == "local" and not curframe(S) then say(S, "local: can only be used in a function") return 1 end
  local i = 2
  while a[i] do
    local x = a[i]
    if x == "--" then i = i + 1 break end
    local s, fl = match(x, "^([-+])(.+)$")
    if not s then break end
    for c in fl:gmatch(".") do
      if not DECLF[c] then say(S, name .. ": " .. s .. c .. ": invalid option")
        vp.write(2, name .. ": usage: " .. (kind == "local" and "local [option] name[=value] ...\n" or name .. " [-aAfFgiIlnrtux] " .. (kind == "typeset" and "name[=value] ..." or "[name[=value] ...]") .. " or " .. name .. " -p [-aAfFilnrtux] [name ...]\n")) return 2 end
      if s == "-" then on[c] = true else off[c] = true end
    end
    i = i + 1
  end
  if kind == "export" then on.x = true end
  if kind == "readonly" then on.r = true end
  if off.p then on.p = true off.p = nil end
  local lon = {} for c in pairs(on) do lon[c] = true end -- (what a listing is filtered by: the - ones, whatever + says)
  for c in pairs(off) do on[c] = nil end -- (-x +x: bash leaves it off)
  if on.n and (on.a or on.A) then on.n = nil end
  local args = table.move(a, i, #a, 1, {})
  if lon.a and lon.A then if #args > 0 then say(S, name .. ": -a: invalid option") return 2 end return 0 end -- (alone: nothing listed)
  -- functions
  if on.f or on.F then
    local function attrs(n) return ((S.fro or {})[n] and "r" or "") .. ((S.ftrace or {})[n] and "t" or "") .. ((S.fexp or {})[n] and "x" or "") end
    if #args == 0 then -- -x/-r/-t pick the functions with that attribute; each is followed by its attributes
      local k = {} for n in pairs(S.funcs) do local at = attrs(n)
        if not ((on.x and not at:find("x")) or (on.r and not at:find("r")) or (on.t and not at:find("t"))) then k[#k + 1] = n end end
      sort(k)
      for _, n in ipairs(k) do local at = attrs(n)
        if on.F then out("declare -f" .. at .. " " .. n .. "\n")
        else out(X.fhead(n) .. ((S.ftext or {})[n] or "{ \n    :\n}") .. "\n" .. (at ~= "" and "declare -f" .. at .. " " .. n .. "\n" or "")) end end
      return 0
    end
    local st = 0
    -- named: printed unless an attribute is being set (-t/-x/-r without -p); -p adds the attributes, as they are after
    local setting = on.t or on.x or on.r or off.t or off.x
    for _, n in ipairs(args) do
      -- (one asked for by -p is told missing, bash; export says so its own way, elsewhere)
      if not S.funcs[n] then st = 1 if on.p and kind ~= "export" then say(S, name .. ": " .. n .. ": not found") end
      else
        if on.t then S.ftrace = S.ftrace or {} S.ftrace[n] = true elseif off.t and S.ftrace then S.ftrace[n] = nil end
        if on.r then S.fro = S.fro or {} S.fro[n] = true end
        if on.x then S.fexp = S.fexp or {} S.fexp[n] = true elseif off.x and S.fexp then S.fexp[n] = nil end
        if on.p or not setting then
          local at = on.p and attrs(n) or ""
          if on.F and S.shopt.extdebug and not on.p then -- (the line and the file it was defined in; under -c or stdin, $0)
            local src = (S.fsrc or {})[n] if src == nil or src == "main" or src == "" then src = S.arg0 end
            out(n .. " " .. tostring((S.fline or {})[n] or 0) .. " " .. tostring(src) .. "\n")
          elseif on.F and on.p then out("declare -f" .. at .. " " .. n .. "\n")
          elseif on.F then out(n .. "\n") else out(X.fhead(n) .. ((S.ftext or {})[n] or "{ \n    :\n}") .. "\n" .. (at ~= "" and "declare -f" .. at .. " " .. n .. "\n" or "")) end
        end
      end
    end
    return st
  end
  -- printing
  -- declare and typeset alone list what set does
  if #args == 0 and not next(lon) and (kind == "declare" or kind == "typeset") then return BB.set(S, {"set"}) end
  if on.p or (#args == 0 and (kind == "declare" or kind == "typeset" or kind == "local")) or (#args == 0 and on.p) or (#args == 0 and (kind == "export" or kind == "readonly")) then
    if #args == 0 then
      local k = {}
      local fr = curframe(S)
      -- (not a name of the shell's own, \0 first: X.upref)
      local all = {} for n, r in pairs(S.vars) do if sub(n, 1, 1) ~= "\0" then all[n] = r end end
      if kind ~= "local" and kind ~= "export" and kind ~= "readonly" then for n, r in pairs(X.dynlisted(S)) do all[n] = r end end
      for n in pairs(X.RODYN) do if not all[n] then all[n] = X.dynrec(S, n) or X.rec(S, n) end end
      for n, r in pairs(all) do
        local okv = true
        if kind == "local" then okv = fr and fr[n] ~= nil end
        if kind == "export" and not r.x then okv = false end
        if kind == "readonly" and not r.ro then okv = false end
        local FIELD = {a = "a", A = "A", i = "i", x = "x", r = "ro", n = "n", l = "lc", u = "uc", t = "t", c = "cap"}
        local want, any = false, false
        for c in pairs(lon) do local f = FIELD[c]
          if f and not (c == "x" and kind == "export") and not (c == "r" and kind == "readonly") then want = true if r[f] then any = true end end end
        if want and not any then okv = false end
        if okv then k[#k + 1] = n end
      end
      sort(k)
      -- (local -p: a local - of the function's shows first, bash)
      if kind == "local" and fr and fr["-"] ~= nil and not (function() for c in pairs(lon) do if c ~= "p" then return true end end end)() then out("local -\n") end
      for _, n in ipairs(k) do
        local r = all[n]
        printvar(S, n, r, (kind == "export" or kind == "readonly") and kind or nil)
      end
      return 0
    end
    local st = 0
    for _, n in ipairs(args) do
      local nn = match(n, "^([^=]*)")
      if nn ~= n then nn = n end -- (name=value: no such variable)
      local r = S.vars[nn] or X.rec(S, nn) or X.dynrec(S, nn) -- a name reference itself, not its target
      if kind == "local" then local fr = curframe(S) if not (fr and fr[nn] ~= nil) then r = nil end end
      if nn == "FUNCNAME" and r and r.a and not next(r.a) and not S.vars[nn] then r = {a = {}, decl = true} end -- (outside a function: no value)
      if nn == "PIPESTATUS" and S.nost and not S.vars[nn] then r = nil end -- (none until a command has completed)
      if r then printvar(S, nn, r) else say(S, name .. ": " .. nn .. ": not found") st = 1 end
    end
    return st
  end
  local st = 0
  local global = on.g or (kind ~= "local" and kind ~= "declare" and kind ~= "typeset")
  -- -g with a local of that name in scope: the global is worked on (it is saved in the outermost frame that shadows it)
  local gs
  local function unswap() if gs then
    if gs.lay then gs.lay.sv[gs.n] = S.vars[gs.n] or false else S.frames[gs.k][gs.n] = S.vars[gs.n] or false end
    S.vars[gs.n] = gs.cur gs = nil end end
  for _, arg in ipairs(args) do
    unswap()
    if arg == "-" and kind == "local" and curframe(S) then
      local fr = curframe(S)
      if not fr["-"] then
        local o, off = {}, nil for k, v in pairs(S.opts) do o[k] = v end
        if S.optoff then off = {} for k, v in pairs(S.optoff) do off[k] = v end end
        -- (bash keeps inherit_errexit with them, and the set -o ones without a letter)
        fr["-"] = {o = o, off = off, ie = S.shopt.inherit_errexit, ic = S.shopt.interactive_comments, ign = opton(S, "ignoreeof"), ea = S.shopt.expand_aliases}
      end
      goto nextarg
    end
    local n, rest = match(arg, "^([%a_][%w_]*)(.*)$")
    local ix, append, value, arr
    if n then
      if sub(rest, 1, 1) == "[" then
        local e = find(rest, "]", 1, true)
        local close = nil
        local d = 0
        for j = 1, #rest do local c = sub(rest, j, j) if c == "[" then d = d + 1 elseif c == "]" then d = d - 1 if d == 0 then close = j break end end end
        if close then ix = sub(rest, 2, close - 1) rest = sub(rest, close + 1) end
      end
      if sub(rest, 1, 2) == "+=" then append = true value = sub(rest, 3)
      elseif sub(rest, 1, 1) == "=" then value = sub(rest, 2)
      elseif rest ~= "" then n = nil end
    end
    if ix == "" then -- (no subscript written)
      if value or append then say(S, n .. "[]: bad array subscript") else say(S, name .. ": `" .. n .. "[]': not a valid identifier") end
      st = 1 goto nextarg end
    if value then
      local id = match(value, "^%zarr(%d+)$") -- only the marker X.darr made (a NUL cannot come from a word)
      if id and S.darr and S.darr[tonumber(id)] then arr = S.darr[tonumber(id)] value = nil end
      -- (assigned already, as the words were expanded: its status kept)
      if arr and arr.done then if (arr.st or 0) ~= 0 then st = arr.st end goto nextarg end
    end
    if not n then say(S, name .. ": `" .. arg .. "': not a valid identifier") st = pf(S, 1)
    elseif (kind == "local" or curframe(S) and not on.g) and X.IGNASG[n] and not S.vars[n] and not (S.undyn and S.undyn[n]) then say(S, name .. ": " .. n .. ": variable may not be assigned value") st = 1
    elseif X.IGNASG[n] and not S.vars[n] and not (S.undyn and S.undyn[n]) then -- (global: nothing made, the shell keeps its own, bash)
    else
      local inf = curframe(S)
      if on.g and inf then
        -- (-gi: the value is evaluated where declare runs, before the global is taken: n=n+1 sees the local n)
        -- (an error there told under the builtin's name)
        if on.i and value and not append and not ix then local p = S.errpfx S.errpfx = name .. ": " local sl = S.inlet S.inlet = true local ok, v = pcall(X.arith, S, value) S.inlet = sl S.errpfx = p if not ok then error(v, 0) end value = tostring(v) end
        for k = 1, #S.frames do if S.frames[k][n] ~= nil then local g = S.frames[k][n] gs = {k = k, n = n, cur = S.vars[n]} S.vars[n] = g or nil break end end
        -- (no local: a value assigned before the function's name, x=tmp f, is the one -g passes; the global beneath)
        if not gs and S.vars[n] and S.vars[n].tmp and S.vars[n].tmp.fn then local L = S.vars[n].tmp
          gs = {lay = L, n = n, cur = S.vars[n]} S.vars[n] = L.sv[n] or nil end
        -- (bash: an element given a value goes to the local; the global is only made an array)
        if gs and ix and (value or arr) then local r = S.vars[n]
          if not r then S.vars[n] = {a = {}} elseif not (r.a or r.A or r.n) and not r.ro then local t = {} if r.v ~= nil then t[0] = r.v end r.a = t r.v = nil r.decl = nil end
          unswap() end
      end
      if not global and inf and not (S.frames[#S.frames][n] ~= nil) then
        -- a readonly global cannot be shadowed; a caller's readonly local can
        local shadow = false
        for k = 1, #S.frames do if S.frames[k][n] ~= nil then shadow = true break end end
        -- (bash's own readonly dynamic ones too)
        if (S.vars[n] and S.vars[n].ro or not S.vars[n] and not ix and X.RODYN[n] and not (S.undyn and S.undyn[n])) and not shadow then say(S, name .. ": " .. n .. ": readonly variable") st = 1 goto nextarg end
        -- local -I (shopt localvar_inherit): the new local starts with the value and attributes of the variable it
        -- hides (a dynamic one's contents as read); a name reference's name as text
        local prev = (on.I or S.shopt.localvar_inherit) and (S.vars[n] or X.rec(S, n))
        local made = mklocal(S, n)
        -- (an array local does not start with the value of a temporary assignment, a=x f: local -a a is empty, bash)
        if made and not prev and (on.a or on.A) then local r = S.vars[n] if r and r.v ~= nil and not r.a and not r.A then r.v = nil r.decl = true end end
        if made and prev then
          local r = S.vars[n]
          for k, x in pairs(prev) do
            if k ~= "n" and k ~= "tmp" and k ~= "decl" then
              if type(x) == "table" then local c = {} for kk, xx in pairs(x) do c[kk] = xx end x = c end
              r[k] = x end end
          r.decl = prev.decl or nil if r.v == nil and not r.a and not r.A then r.decl = true end -- (one declared and never set stays so)
        end
      elseif not global and inf then mklocal(S, n) -- (local again: under a temporary assignment it is made over)
      end
      local noattr
      -- attributes and values given to a name reference go to the variable it names
      if ix and not on.n and S.vars[n] and S.vars[n].n and (value or arr or not S.vars[X.deref(S, n)]) then -- (an element of it given a value, or of nothing: it is a reference no longer)
        if value or arr then say(S, "warning: " .. n .. ": removing nameref attribute") end S.vars[n].n = nil S.vars[n].v = nil
      elseif off.n and value and not arr and not ix and S.vars[n] and S.vars[n].n then
        -- (+n with a value: the value goes to the variable it names, then it is a reference no longer, bash)
        local d, dix = X.deref(S, n)
        if d ~= "\0" and not dix and d ~= n then X.assign(S, d, nil, append, value) value = nil end
      elseif not on.n and not off.n and S.vars[n] and S.vars[n].n then
        local d, dix = X.deref(S, n)
        -- (one naming an element: attributes go to its array, a value to the element)
        if d ~= "\0" and not dix and d ~= n then n = d
          -- (-g: the variable it names is the global one, a local of that name set aside)
          if on.g and inf and not gs then for k = 1, #S.frames do if S.frames[k][n] ~= nil then gs = {k = k, n = n, cur = S.vars[n]} S.vars[n] = S.frames[k][n] or nil break end end end
          if not global and inf and S.frames[#S.frames][n] == nil and not (S.vars[n] and S.vars[n].ro) then mklocal(S, n) end
        elseif d ~= "\0" and dix and not ix then n, ix = d, dix
          -- (readonly and export: an element is no name; told, the status kept, a value still assigned, no attribute)
          if kind == "readonly" or kind == "export" then say(S, name .. ": `" .. d .. "[" .. dix .. "]': not a valid identifier") noattr = true end end
      end
      local r = S.vars[n]
      -- (bash's own readonly dynamic ones: no local of them; else they stay dynamic, -x exporting the value)
      -- (any dynamic one given -x with no value, as export does: RANDOM, LINENO, BASH_SUBSHELL)
      if not r and not ix and not (S.undyn and S.undyn[n]) and (X.RODYN[n] or on.x and not value and not arr and X.dynv(S, n) ~= nil) then
        if not value and not arr and not off.r then S.dynx = S.dynx or {}
          if on.x then S.dynx[n] = true elseif off.x then S.dynx[n] = nil end goto nextarg end
      end
      -- (readonly: no value, and no attribute given or taken that shapes one: -aAilucn, +aAiluc, +n of a reference; the shell's own readonly ones too)
      if (r and r.ro or not r and X.RODYN and X.RODYN[n] and not (S.undyn and S.undyn[n]) and (value or arr or off.r)) and (value or arr or off.r or off.n and r and r.n or on.a or on.A or on.i or on.u or on.l or on.c or on.n or off.i or off.u or off.l or off.c or off.a or off.A) then if name == "readonly" then X.rosay(S, n) else say(S, name .. ": " .. n .. ": readonly variable") end st = pf(S, 1, name == "readonly") goto nextarg end
      -- (BASH_ALIASES and BASH_CMDS are associative arrays before they are made)
      local dynA = not r and X.DYNAA[n] and not (S.undyn and S.undyn[n])
      local made = not r
      if not r and not (dynA and on.a and not on.A) then r = {decl = true} S.vars[n] = r end
      if on.A and r and r.a then
        if arr then say(S, n .. ": cannot convert indexed to associative array") if S.script then error({k = "exit", n = 1, err = true}, 0) end error({k = "abort", n = 1, soft = true}, 0) end
        say(S, name .. ": " .. n .. ": cannot convert indexed to associative array") st = 1 goto nextarg end
      if on.n and (r.a or r.A) then say(S, name .. ": " .. n .. ": reference variable cannot be an array") st = 1 goto nextarg end
      -- (a reference's name must be a variable's: the value it has, or the one given)
      if on.n and not r.n and ((value and not X.refname(value)) or (not value and not arr and r.v ~= nil and not X.refname(r.v))) then
        say(S, name .. ": `" .. (value or r.v) .. "': invalid variable name for name reference") st = 1 if made then S.vars[n] = nil end goto nextarg end
      -- (-a or -A on a reference that refers to nothing: no longer a reference)
      if (on.a or on.A) and r and r.n and (r.v or "") == "" then r.n = nil end
      if on.a and not on.A and (dynA or r.A) then
        -- (a compound value given: bash takes it as an assignment error, which ends a script)
        -- (in a function: told twice, the second time by the builtin, and it goes on; a global's under the function's name)
        if arr and curframe(S) then say(S, (global and tostring(X.sv(S, "FUNCNAME")) .. ": " or "") .. n .. ": cannot convert associative to indexed array")
        elseif arr then say(S, n .. ": cannot convert associative to indexed array") if S.script then error({k = "exit", n = 1, err = true}, 0) end error({k = "abort", n = 1, soft = true}, 0) end
        say(S, name .. ": " .. n .. ": cannot convert associative to indexed array") st = 1 goto nextarg end
      if off.a and r.a or off.A and r.A then say(S, name .. ": " .. n .. ": cannot destroy array variables in this way") st = 1 goto nextarg end
      -- (name[sub] without a value declares an indexed array)
      if (on.a or ix and not value and not arr and not on.A) and not r.a and not r.A then local t = {} if r.v ~= nil then t[0] = r.v end r.a = t r.v = nil end
      if on.A and not r.A then r.A, r.K, r.H = {}, {}, nil if r.v ~= nil then r.A["0"] = r.v r.K[1] = "0" end r.v = nil end
      -- a compound value given as text, to an array (an element given one with -a/-A: the whole array): parsed and
      -- expanded as an array value (export and readonly take it as text)
      if value and (kind == "declare" or kind == "typeset" or kind == "local" or (kind == "export" or kind == "readonly") and (on.a or on.A)) and (r.a or r.A) and match(value, "^%(.*%)$")
        and (not ix or on.a or on.A) then
        local ok, code = pcall(X.compoundfn, S, value)
        if ok and code then arr = {f = code, append = append} value = nil ix = nil end
      end
      if on.i then r.i = true elseif off.i then r.i = nil end
      local ncase = (on.l and 1 or 0) + (on.u and 1 or 0) + (on.c and 1 or 0)
      if ncase > 1 then r.lc, r.uc, r.cap = nil, nil, nil -- (more than one at once: bash keeps none)
      else
        if on.l then r.lc = true r.uc, r.cap = nil, nil elseif off.l then r.lc = nil end
        if on.u then r.uc = true r.lc, r.cap = nil, nil elseif off.u then r.uc = nil end
        if on.c then r.cap = true r.lc, r.uc = nil, nil elseif off.c then r.cap = nil end
      end
      if noattr then elseif on.x then r.x = true elseif off.x then r.x = nil end
      if on.n and value and not arr then
        if append and r.n and r.v then value = r.v .. value end
        value = X.casefold(S, r, value)
        -- (with -i: bash makes no reference to a name, and says nothing)
        if r.i and (isname(value) or match(value, "^[%a_][%w_]*%[.*%]$")) then st = 1
          if r.decl and r.v == nil and not r.a and not r.A then S.vars[n] = nil end goto nextarg end
        -- (a function's local naming itself, local -n x=$1 with x: the variable it hides, told, bash; see X.upref)
        local up = value == n and X.upref(S, n)
        if up then say(S, name .. ": warning: " .. n .. ": circular name reference")
        elseif value == n then say(S, name .. ": " .. n .. ": nameref variable self references not allowed") st = 1
          if r.decl and r.v == nil and not r.a and not r.A then S.vars[n] = nil end goto nextarg end
        if not X.refname(value) then
          say(S, name .. ": `" .. value .. "': invalid variable name for name reference") st = 1
          if r.decl and r.v == nil and not r.a and not r.A then S.vars[n] = nil end goto nextarg end
        r.n = true r.v = value r.up = up or nil r.a, r.A, r.K, r.H = nil, nil, nil, nil value = nil
        if S.opts.allexport then r.x = true end
      elseif on.n then r.n = true elseif off.n then r.n = nil end
      if on.t then r.t = true elseif off.t then r.t = nil end
      if arr and ix then X.listmember(S, n .. "[" .. ix .. "]") end
      if arr then X.setarr(S, n, arr.append, arr.f, on.A and "A" or nil)
      elseif value then
        -- (its subscript is expanded here once more; a bad one fails this operand, the others go on)
        if ix then
          -- (the name is an indexed array first, a scalar's value its element 0, even when the subscript is bad, bash)
          if r and not r.n and not r.a and not r.A then r.a = {} if r.v ~= nil then r.a[0] = r.v r.v = nil end end
          local ok, e = pcall(function()
            -- (an indexed one's written @ or *: a bad subscript)
            if (ix == "@" or ix == "*") and not (r and r.A) then say(S, n .. "[" .. ix .. "]: bad array subscript") error({k = "abort", n = 1, badix = true}, 0) end
            X.assignel(S, n, n .. "[" .. ix .. "]", X.aindex(S, n, ix, false, true), append, value) end)
          -- (a global one made here is then an empty array; a local one stays as declared, bash)
          if not ok then if type(e) == "table" and e.badix then if not (not global and inf) and r and r.a then r.decl = nil end st = 1 goto nextarg end error(e, 0) end
        else
          X.assign(S, n, nil, append, value)
        end
      end
      r = S.vars[n]
      -- (set -a: a variable a declare makes, with or without a value, is exported, an array not)
      if r and made and S.opts.allexport and not r.a and not r.A and not off.x then r.x = true end
      if r and on.r and not noattr then r.ro = true end
      if r and (value or arr) then r.decl = nil end -- (an array declared without a value stays unset, as in bash)
      if r and r.v == nil and not r.a and not r.A then r.decl = true end
    end
    ::nextarg::
  end
  unswap()
  return st
end
BB.declare = function(S, a) return declare(S, a, "declare") end
BB.typeset = function(S, a) return declare(S, a, "typeset") end
BB["local"] = function(S, a) return declare(S, a, "local") end
BB.export = function(S, a)
  X.xtlater(S)
  local i = 2
  local unexp, fn, prn, arr, arrs = false, false, false, nil, nil
  while a[i] and a[i] ~= "--" and match(a[i], "^%-.") do
    for c in sub(a[i], 2):gmatch(".") do if c == "n" then unexp = true elseif c == "f" then fn = true elseif c == "p" then prn = true
      elseif c == "a" or c == "A" then arr = c arrs = arrs or {} arrs[c] = true -- (bash takes these too: for a name given a value)
      else say(S, "export: -" .. c .. ": invalid option") vp.write(2, "export: usage: export [-fn] [name[=value] ...] or export -p [-f]\n") return pf(S, 2) end end
    i = i + 1
  end
  if a[i] == "--" then i = i + 1 end
  if fn and arr and not a[i] then return 0 end -- (export -af: nothing)
  if fn and not a[i] then return declare(S, {"export", "-fx"}, "declare") end -- export -f / -pf: the exported functions (with names: those exported, bash)
  -- (export -p NAME...: -p is passed over, the names are exported, bash)
  if not a[i] then -- (-a, -A: the exported arrays of that kind, the shell's own among them)
    local all = {} for n, r in pairs(S.vars) do if sub(n, 1, 1) ~= "\0" then all[n] = r end end
    if arr then for n, r in pairs(X.dynlisted(S)) do if not all[n] then all[n] = r end end
    else for n, on in pairs(S.dynx or {}) do if on and not all[n] then all[n] = X.dynrec(S, n) end end end -- (an exported dynamic one: SHELLOPTS)
    local k = {} for n, r in pairs(all) do if r.x and not (arrs and (arrs.a and not r.a or arrs.A and not r.A)) then k[#k + 1] = n end end sort(k)
    for _, n in ipairs(k) do printvar(S, n, all[n], "export") end
    return 0
  end
  local st = 0
  for j = i, #a do
    local n, op, v = match(a[j], "^([%a_][%w_]*)(%+?=)(.*)$")
    if not n or fn then n = a[j] end -- (-f: the word is the function's name, = and all)
    -- (a name with a slash: never passed in the environment, bash)
    if fn and S.funcs[n] and find(n, "/", 1, true) and not unexp then say(S, "export: " .. n .. ": cannot export") st = 1
    elseif fn then if S.funcs[n] then S.fexp = S.fexp or {} S.fexp[n] = not unexp or nil else say(S, "export: " .. n .. ": not a function") st = 1 end
    elseif not isname(n) then -- (name[sub]=value: the name and subscript are told)
      say(S, "export: `" .. (match(a[j], "^([%a_][%w_]*%[.-%])=") or a[j]) .. "': not a valid identifier") st = pf(S, 1)
    elseif arr and v then
      local da = {"export", "-" .. arr} if unexp then da[#da + 1] = "+x" end da[#da + 1] = a[j]
      local s2 = declare(S, da, "export") if s2 ~= 0 then st = s2 end
      if not unexp and S.vars[n] then S.vars[n].x = true end -- (marked even when the value was refused)
    else
      if v then
        local id = match(v, "^%zarr(%d+)$")
        local dd = id and S.darr and S.darr[tonumber(id)]
        -- a readonly variable is told and marked; the other operands go on (a list made as the words were expanded: done)
        local ok, e = true, nil
        if dd and dd.done then if (dd.st or 0) ~= 0 then st = dd.st end
        else ok, e = pcall(function()
          if dd then local d = S.darr[tonumber(id)] X.setarr(S, n, d.append, d.f)
          else X.assign(S, n, nil, op == "+=", v) end end) end
        -- (posix, or a list for a readonly variable: fatal, bash)
        if not ok then if type(e) == "table" and (e.ro and not id or e.badix) and not S.opts.posix then st = 1
          elseif type(e) == "table" and e.ro and id then e.ro = nil error(e, 0) else error(e, 0) end end
      end
      local d, dix = X.deref(S, n) if d ~= "\0" and not dix then n = d end -- (export -n too: the variable referred to)
      -- (one referring to an element: told, the status kept, nothing marked)
      if d ~= "\0" and dix then if not unexp then say(S, "export: `" .. d .. "[" .. dix .. "]': not a valid identifier") end goto nextx end
      local r = S.vars[n]
      if not r and X.dynv(S, n) ~= nil then S.dynx = S.dynx or {} S.dynx[n] = not unexp or nil goto nextx end -- (a dynamic one stays so)
      if not r and not unexp then r = {decl = true} S.vars[n] = r end -- (export -n of nothing makes nothing)
      if r then r.x = (not unexp) or nil end
    end
    ::nextx::
  end
  return st
end
BB.readonly = function(S, a)
  X.xtlater(S)
  local i = 2
  local fl = {}
  while a[i] and match(a[i], "^%-.") and a[i] ~= "--" do
    for c in sub(a[i], 2):gmatch(".") do
      if not find("aAfp", c, 1, true) then say(S, "readonly: -" .. c .. ": invalid option")
        vp.write(2, "readonly: usage: readonly [-aAf] [name[=value] ...] or readonly -p\n") return pf(S, 2) end
      fl[c] = true end
    i = i + 1 end
  if a[i] == "--" then i = i + 1 end
  -- the readonly functions (named: -p is passed over, those are made readonly)
  if fl.f and not a[i] then return declare(S, {"readonly", "-fr"}, "declare") end
  if fl.p and a[i] then fl.p = nil end -- (readonly -p NAME...: -p is passed over)
  if fl.f then
    local st, keep = 0, {"readonly", "-fr"}
    for j = i, #a do if S.funcs[a[j]] then keep[#keep + 1] = a[j] else say(S, "readonly: " .. a[j] .. ": not a function") st = 1 end end
    if #keep > 2 then local s2 = declare(S, keep, "declare") if s2 ~= 0 then st = s2 end end
    return st
  end
  if not a[i] or fl.p then
    local k, all = {}, {} for n, r in pairs(S.vars) do if r.ro and sub(n, 1, 1) ~= "\0" and not (fl.a and not r.a or fl.A and not r.A) then k[#k + 1] = n all[n] = r end end
    for n in pairs(X.RODYN) do if not all[n] then all[n] = X.dynrec(S, n) or X.rec(S, n) if all[n] then k[#k + 1] = n end end end
    sort(k)
    for _, n in ipairs(k) do printvar(S, n, all[n], "readonly") end
    return 0
  end
  -- (an array element is no name readonly takes, with a value or not)
  local bad = 0
  do local keep = {} for j = i, #a do local nm = match(a[j], "^([^=]*)") if find(nm, "[", 1, true) and match(nm, "^[%a_][%w_]*%[") then
      say(S, "readonly: `" .. nm .. "': not a valid identifier") bad = 1 else keep[#keep + 1] = a[j] end end
    a = {table.unpack(a, 1, i - 1)} for _, x in ipairs(keep) do a[#a + 1] = x end
    if #keep == 0 then return pf(S, bad) end end
  -- -a and -A act on the names given a value (bash: a name alone is made readonly as it is)
  local b, b0 = {"readonly"}, {"readonly"}
  for c in pairs(fl) do if c ~= "p" then b[#b + 1] = "-" .. c if c ~= "a" and c ~= "A" then b0[#b0 + 1] = "-" .. c end end end
  b[#b + 1] = "--" b0[#b0 + 1] = "--" -- (what follows is operands, as given)
  if not (fl.a or fl.A) then for j = i, #a do b[#b + 1] = a[j] end local s2 = declare(S, b, "readonly") return s2 ~= 0 and s2 or bad end
  local st = bad
  for j = i, #a do
    local c = find(a[j], "=", 1, true) and b or b0
    local x = {table.unpack(c)} x[#x + 1] = a[j]
    local s2 = declare(S, x, "readonly") if s2 ~= 0 then st = s2 end
  end
  return st
end
-- the call stack's own arrays: bash refuses to unset them
local NOUNSET = {BASH_SOURCE = true, BASH_LINENO = true, BASH_ARGV = true, BASH_ARGC = true}
BB.unset = function(S, a)
  local i, mode = 2, nil
  local seen = {}
  while a[i] and match(a[i], "^%-.") and a[i] ~= "--" do
    for c in sub(a[i], 2):gmatch(".") do if c == "f" then mode = "f" elseif c == "v" then mode = "v" elseif c == "n" then mode = "n"
      else say(S, "unset: -" .. c .. ": invalid option") vp.write(2, "unset: usage: unset [-f] [-v] [-n] [name ...]\n") return pf(S, 2) end
      seen[c] = true end
    i = i + 1
  end
  if seen.f and seen.v then say(S, "unset: cannot simultaneously unset a function and a variable") return 1 end
  -- (-f with -n, in either order: the function; -n with -v: the reference itself)
  if seen.f then mode = "f" elseif seen.n and mode == "v" then mode = "n" end
  if a[i] == "--" then i = i + 1 end
  local st = 0
  -- (unsetting POSIXLY_CORRECT ends posix mode)
  if mode ~= "f" and S.opts.posix then for j = i, #a do if a[j] == "POSIXLY_CORRECT" then
    local r = S.vars.POSIXLY_CORRECT if not (r and r.ro) then setopt(S, "posix", false) S.opts.posix = nil end end end end
  for j = i, #a do
    local n = a[j]
    if mode == "f" then if S.funcs[n] and S.fro and S.fro[n] then say(S, "unset: " .. n .. ": cannot unset: readonly function") st = 1 else S.funcs[n] = nil if S.ftrace then S.ftrace[n] = nil end if S.fexp then S.fexp[n] = nil end end
    else
      local mode = mode -- (this name's: see below)
      if mode ~= "n" and isname(n) then
        local d, dix = X.deref(S, n)
        -- (through a reference: a variable only, not a function of its target's name, bash)
        if d ~= n and mode == nil then mode = "v" end
        if dix then n = d .. "[" .. dix .. "]" elseif d ~= "\0" then n = d end
      end
      local nn, ix = match(n, "^([%a_][%w_]*)%[(.*)%]$")
      local _, rix if nn then _, rix = X.deref(S, nn) end
      if nn and rix then -- (a reference to an element, subscripted: bash unsets nothing)
      elseif nn then
        nn = X.deref(S, nn)
        local r = S.vars[nn]
        local ix0 = ix
        if r and ix ~= "@" and ix ~= "*" and (find(ix, "[$`'\"\\]") or r.A and sub(ix, 1, 1) == "~") then ix = X.aindex(S, nn, ix, true, true) end -- (expanded once)
        if X.isro(S, nn) then say(S, "unset: " .. nn .. ": cannot unset: readonly variable") st = pf(S, 1)
        elseif NOUNSET[nn] then say(S, "unset: " .. nn .. ": cannot unset") st = pf(S, 1)
        elseif r then
          if (ix == "@" or ix == "*") and not r.A then -- an indexed array is emptied (an associative one has such keys)
            if r.a then r.a = {} else say(S, "unset: " .. nn .. ": not an array variable") st = 1 end
          -- (an associative array's key that expands to nothing is a bad subscript; one written empty is no key)
          elseif r.A and ix == "" and ix0 ~= "" then say(S, "unset: [" .. ix0 .. "]: bad array subscript") st = 1
          elseif r.A then X.aput(r.A, ix, nil) X.adel(r, ix)
          -- (an indexed array's empty subscript names no element: nothing goes, bash)
          elseif r.a and ix == "" then
          elseif r.a then local x = X.subint(S, ix)
            if x < 0 then local k = X.akeys(r.a) x = (k[#k] or -1) + 1 + x end
            if x < 0 then say(S, "unset: [" .. ix .. "]: bad array subscript") st = 1 else X.aput(r.a, x, nil) end
          elseif (X.subint(S, ix)) == 0 then BB.unset(S, {"unset", "-v", nn})
          -- (a scalar has no other element, bash)
          else say(S, "unset: " .. nn .. ": not an array variable") st = 1 end
        end
      elseif not isname(n) and mode == nil then if S.funcs[n] and S.fro and S.fro[n] then say(S, "unset: " .. n .. ": cannot unset: readonly function") st = 1 else S.funcs[n] = nil if S.fexp then S.fexp[n] = nil end end
      elseif not isname(n) then say(S, "unset: `" .. n .. "': not a valid identifier") st = pf(S, 1)
      elseif mode ~= "f" and not S.vars[n] and X.RODYN[n] then say(S, "unset: " .. n .. ": cannot unset: readonly variable") st = pf(S, 1)
      elseif mode ~= "f" and NOUNSET[n] then say(S, "unset: " .. n .. ": cannot unset") st = pf(S, 1)
      else
        local r = S.vars[n]
        -- (PIPESTATUS stays what it is, bash)
        if mode ~= "n" and not (r and r.ro) and n ~= "PIPESTATUS" then X.undyn(S, n) end
        -- (GLOBIGNORE unset, also one never set: dotglob is off, bash)
        if n == "GLOBIGNORE" and mode ~= "n" and not (r and r.ro) then S.shopt.dotglob = false end
        -- unset -n: only a name reference (a readonly variable is still refused, bash)
        if mode == "n" and r and not r.n and not r.ro then r = nil end
        if r and r.ro then say(S, "unset: " .. n .. ": cannot unset: readonly variable") st = pf(S, 1)
        elseif r then
          -- a local of the current function stays local (and unset)
          -- a local of a calling function is removed: the variable it shadowed shows again
          local fr = curframe(S)
          if n == "PATH" then S.hashed = nil end -- (as an assignment to it: the table is emptied)
          if n == "GLOBIGNORE" then S.shopt.dotglob = false end
          if n == "BASH_XTRACEFD" then X.xtfd(S, nil) end
          if r.tmp then local sv = r.tmp.sv S.vars[n] = sv[n] or nil sv[n] = nil
          elseif fr and fr[n] ~= nil then S.vars[n] = {decl = true}
          else
            local up
            for k = #S.frames - 1, 1, -1 do if S.frames[k][n] ~= nil then up = S.frames[k] break end end
            if up and S.shopt.localvar_unset then S.vars[n] = {decl = true}
            elseif up then S.vars[n] = up[n] or nil up[n] = nil else S.vars[n] = nil end
          end
        elseif mode == nil and S.funcs[n] then if S.fro and S.fro[n] then say(S, "unset: " .. n .. ": cannot unset: readonly function") st = 1 else S.funcs[n] = nil if S.fexp then S.fexp[n] = nil end end end
      end
    end
  end
  return st
end
BB.shift = function(S, a)
  local n = 1
  local i = a[2] == "--" and 3 or 2
  if a[i] then n = X.decint(a[i])
    if not n then say(S, "shift: " .. a[i] .. ": numeric argument required") return pf(S, 2) end
    if a[i + 1] then toomany(S, "shift") end
    if n < 0 then say(S, "shift: " .. a[i] .. ": shift count out of range") return 1 end end
  if n > #S.pos then if S.shopt.shift_verbose then say(S, "shift: " .. (a[i] and a[i] .. ": " or "") .. "shift count out of range") end return 1 end
  S.pos = table.move(S.pos, n + 1, #S.pos, 1, {})
  return 0
end
-- builtins whose assignment to a readonly variable fails them, not the line (see R.exec)
X.ROSOFT = {export = true, printf = true, let = true, read = true, mapfile = true, readarray = true, getopts = true}
BB.let = function(S, a)
  if a[2] == "--" then a = {a[1], table.unpack(a, 3)} end -- (the end of the options, as for any builtin)
  if #a < 2 then say(S, "let: expression expected") return 1 end
  local v = 0
  for i = 2, #a do local sl = S.inlet S.inlet = true local ok, r = pcall(X.asoft, S, "let: ", a[i]) S.inlet = sl if not ok then if r == X.AFAIL then return 1 end error(r, 0) end v = r end
  return v ~= 0 and 0 or 1
end

-- traps ----------------------------------------------------------------------------------------
local SIGS = {HUP = 1, INT = 2, QUIT = 3, ILL = 4, TRAP = 5, ABRT = 6, BUS = 7, FPE = 8, KILL = 9, USR1 = 10, SEGV = 11, USR2 = 12, PIPE = 13,
  ALRM = 14, TERM = 15, STKFLT = 16, CHLD = 17, CONT = 18, STOP = 19, TSTP = 20, TTIN = 21, TTOU = 22, URG = 23, XCPU = 24, XFSZ = 25,
  VTALRM = 26, PROF = 27, WINCH = 28, IO = 29, PWR = 30, SYS = 31}
for n = 34, 64 do SIGS[n <= 49 and (n == 34 and "RTMIN" or "RTMIN+" .. (n - 34)) or (n == 64 and "RTMAX" or "RTMAX-" .. (64 - n))] = n end
local SIGN = {} for k, v in pairs(SIGS) do SIGN[v] = k end
-- the table of trap -l and kill -l
local function siglist() local o, c = {}, 0
  for n = 1, 64 do if SIGN[n] then c = c + 1 o[#o + 1] = format("%2d) SIG%s", n, SIGN[n]) .. (c % 5 == 0 and "\n" or "\t") end end
  out(concat(o) .. (c % 5 == 0 and "" or "\n")) end
local function sigkey(s)
  local u = s:upper()
  if u == "EXIT" then return 0 end
  if u == "DEBUG" or u == "RETURN" or u == "ERR" then return u end
  -- (a number as bash reads one: blanks around it, a + and leading zeros allowed)
  do local d = match(s, "^%s*%+?(%d+)%s*$") if d then local n = tonumber(d) if n == 0 then return 0 end if n >= 1 and n <= 64 then return n end return nil end end
  u = gsub(u, "^SIG", "")
  do local d = match(u, "^RTMIN%+%s*(%d+)$") if d then local n = 34 + tonumber(d) if n <= 64 then return n end return nil end end
  return SIGS[u]
end
local function signame(k, S) if k == 0 then return "EXIT" end if type(k) == "string" then return k end return ((S and S.opts.posix) and "" or "SIG") .. (SIGN[k] or tostring(k)) end
-- the traps trap -p shows: a subshell's view; in a function or sourced file that is not traced, none for DEBUG and
-- RETURN, which it does not see (bash)
function X.trapview(S)
  if S.ptraps then return S.ptraps end
  if S.dbgoff and (S.depth > 0 or (S.sourcing or 0) > 0) and (S.traps.DEBUG or S.traps.RETURN) then
    -- (a RETURN trap the function set itself it sees)
    local own = S.depth > 0 and (S.sourcing or 0) == 0 and S.retgen ~= S.retgen0
    local v = {} for k, x in pairs(S.traps) do if k ~= "DEBUG" and (k ~= "RETURN" or own) then v[k] = x end end return v end
  return S.traps
end
-- all (trap -p in posix mode): every condition, the ones at their default as -
local function trapprint(S, keys, all)
  local T = X.trapview(S)
  if all and not keys then keys = {0} for n = 1, 64 do keys[#keys + 1] = n end keys[#keys + 1] = "DEBUG" keys[#keys + 1] = "ERR" keys[#keys + 1] = "RETURN" end
  -- a signal ignored when the shell started stays ignored (a non-interactive shell cannot trap it): listed as ''
  if not S.inter then local c = {} for k, v in pairs(T) do c[k] = v end
    for n = 1, 64 do if c[n] == nil and R.startign(S, n) then c[n] = "" end end T = c end
  if not keys then
    keys = {}
    for k in pairs(T) do keys[#keys + 1] = k end
    sort(keys, function(x, y)
      local function o(z) if z == 0 then return -1 end if type(z) == "number" then return z end return ({DEBUG = 100, ERR = 101, RETURN = 102})[z] or 103 end
      return o(x) < o(y) end)
  end
  for _, k in ipairs(keys) do if T[k] then out("trap -- '" .. gsub(T[k], "'", "'\\''") .. "' " .. signame(k, S) .. "\n")
    elseif all then out("trap -- - " .. signame(k, S) .. "\n") end end
end
local trapb
BB.trap = function(S, a) local r = trapb(S, a) R.exitsigs(S) return r end
trapb = function(S, a)
  local i = 2
  local fl = {}
  while a[i] and match(a[i], "^%-.") and a[i] ~= "--" do
    for c in sub(a[i], 2):gmatch(".") do
      if c == "l" or c == "p" or c == "P" then fl[c] = true
      else say(S, "trap: -" .. c .. ": invalid option") vp.write(2, "trap: usage: trap [-Plp] [[action] signal_spec ...]\n") return pf(S, 2) end
    end
    i = i + 1
  end
  if a[i] == "--" and (fl.p or fl.P or fl.l) then i = i + 1 end
  if fl.p and fl.P then say(S, "trap: cannot specify both -p and -P") return pf(S, 2) end
  if fl.l then siglist() return 0 end
  if fl.P and not a[i] then say(S, "trap: -P requires at least one signal name") return 2 end
  if fl.p or fl.P then
    if not a[i] then trapprint(S, nil, S.opts.posix) return 0 end
    -- (each in its turn: an invalid signal is told there, and fails the command)
    local st = 0
    for j = i, #a do local k = sigkey(a[j])
      if not k then say(S, "trap: " .. a[j] .. ": invalid signal specification") st = 1
      elseif fl.P then local T = X.trapview(S) if T[k] then out(T[k] .. "\n") end
      else trapprint(S, {k}, S.opts.posix) end end
    return st
  end
  if a[i] == "--" then i = i + 1 end
  if not a[i] then trapprint(S) return 0 end
  local act = a[i]
  local sigs = {}
  -- one operand that names no condition (foo, 99, -) is a usage error; posix mode: an action and no condition
  -- is one too (a number alone still resets)
  if not a[i + 1] and sigkey(act) == nil then vp.write(2, "trap: usage: trap [-Plp] [[action] signal_spec ...]\n") return pf(S, 2) end
  if S.opts.posix and not a[i + 1] and not match(act, "^%d+$") then vp.write(2, "trap: usage: trap [-Plp] [[action] signal_spec ...]\n") return pf(S, 2) end
  -- (a signal's number first: all are reset; another number is an action)
  if (sigkey(act) ~= nil and not a[i + 1]) or act == "-" or (match(act, "^%d+$") and sigkey(act) ~= nil) then
    -- reset (an invalid one is reported, the others are reset)
    local st = 0
    for j = (act == "-" and i + 1 or i), #a do
      local k = sigkey(a[j])
      if not k then say(S, "trap: " .. a[j] .. ": invalid signal specification") st = 1
      -- (one a function or sourced file that is not traced does not see: left as it is, bash)
      elseif (k == "DEBUG" or k == "RETURN") and S.dbgoff and (S.depth > 0 or (S.sourcing or 0) > 0) then
        -- (a RETURN trap the function set itself is its own: removing it gives back the one there when it was called,
        -- which it does not run, bash)
        if k == "RETURN" and S.depth > 0 and S.retgen ~= S.retgen0 then S.traps.RETURN = S.retent S.retgen = S.retgen0 end
      elseif k == "DEBUG" or k == "RETURN" then S.traps[k] = nil if k == "DEBUG" then X.dbgsync(S) end
      else local r = B.trap(S, {"trap", "-", tostring(k == "ERR" and "ERR" or k)}) if r ~= 0 then st = r end end
    end
    S.ptraps = nil
    return st
  end
  local st = 0
  for j = i + 1, #a do
    local k = sigkey(a[j])
    if not k then say(S, "trap: " .. a[j] .. ": invalid signal specification") st = 1
    elseif k == "DEBUG" or k == "RETURN" then
      S.traps[k] = act
      if k == "DEBUG" then if (S.depth > 0 or (S.sourcing or 0) > 0) and act ~= "" and act ~= "-" then S.dbgoff = false end X.dbgsync(S) else S.retgen = (S.retgen or 0) + 1 end
    else
      local r = B.trap(S, {"trap", act, tostring(k)})
      if r ~= 0 then st = r end
    end
  end
  S.ptraps = nil
  return st
end

-- source, eval, return ------------------------------------------------------------------------------
local function findsrc(S, p)
  if find(p, "/", 1, true) then return p end
  if S.shopt.sourcepath ~= false then
    for d in ((scalar(S, "PATH") or "") .. ":"):gmatch("([^:]*):") do d = R.tildepath(S, d)
      local f = (d == "" and "." or d) .. "/" .. p
      local s = vp.stat(f)
      -- (any readable file that is no directory: /dev/null too, bash)
      if s and s.type ~= "d" and vp.access(f, "r") then return f end
    end
    if S.opts.posix then return nil end -- (posix mode: not from the working directory)
  elseif S.opts.posix then return nil end -- (nor with sourcepath off)
  return p
end
BB.source = function(S, a)
  if S.evalee == S.depth then S.evalee = nil return X.noexempt(S, BB.source, S, a) end
  S.evalee = nil
  local i = 2
  local spath
  local use = a[1] .. ": usage: " .. a[1] .. " [-p path] filename [arguments]\n"
  while a[i] and match(a[i], "^%-.") and a[i] ~= "--" do
    if a[i] == "-p" then
      if not a[i + 1] then say(S, a[1] .. ": -p: option requires an argument") vp.write(2, use) return pf(S, 2) end
      spath = a[i + 1] i = i + 2
    elseif sub(a[i], 1, 2) == "-p" then spath = sub(a[i], 3) i = i + 1 -- (-pPATH)
    else say(S, a[1] .. ": " .. sub(a[i], 1, 2) .. ": invalid option") vp.write(2, use) return pf(S, 2) end
  end
  if a[i] == "--" then i = i + 1 end
  local p = a[i]
  if not p then say(S, a[1] .. ": filename argument required") vp.write(2, use) return pf(S, 2) end
  local f
  if spath and not find(p, "/", 1, true) then -- -p: the file is looked for in PATH-like list given, nowhere else
    for d in (spath .. ":"):gmatch("([^:]*):") do
      local c = (d == "" and "." or d) .. "/" .. p
      local s = vp.stat(c)
      if s and s.type ~= "d" and vp.access(c, "r") then f = c break end -- (a device too: -p /dev null)
    end
    if not f then say(S, a[1] .. ": " .. p .. ": file not found") return pf(S, 1, true) end
  else f = findsrc(S, p) if not f then say(S, a[1] .. ": " .. p .. ": file not found") return pf(S, 1, true) end end
  local fs = vp.stat(f)
  if fs and fs.type == "d" then say(S, a[1] .. ": " .. p .. ": is a directory") return 1 end -- (not fatal, posix mode too)
  local text, e = R.source(S, f)
  if not text then
    say(S, p .. ": " .. (type(e) == "string" and e ~= "" and e or "No such file or directory"))
    return pf(S, 1, true)
  end
  if find(text, "\0", 1, true) then
    -- (bash: more than 512 NUL bytes make the file binary; fewer are taken out, each one with the byte after it let
    -- through unlooked at, and a NUL so let through ends the text)
    local _, nn = gsub(text, "%z", "")
    if nn > 512 then say(S, a[1] .. ": " .. p .. ": cannot execute binary file") return pf(S, 126, true) end
    local o, i, n = {}, 1, #text
    while i <= n do
      local j = find(text, "\0", i, true)
      if not j then o[#o + 1] = sub(text, i) break end
      o[#o + 1] = sub(text, i, j - 1) o[#o + 1] = sub(text, j + 1, j + 1) i = j + 2
    end
    text = concat(o)
    local z = find(text, "\0", 1, true) if z then text = sub(text, 1, z - 1) end
  end
  local sp = S.pos
  if a[i + 1] then S.pos = table.move(a, i + 1, #a, 1, {}) end
  -- (whether set changed them is this file's own business: a nested source given arguments keeps its set to itself)
  -- (one without arguments: a set -- before it counts as undone, one in it as done, bash)
  local np, ps0, d0 = S.pos, S.posset, S.depth
  if a[i + 1] then S.posset = 0 else S.posset = S.posset and 0 end
  local s = {}
  S.fstack = S.fstack or {}
  local stk = S.fstack
  local fdisp = X.fullsrc(S, f)
  stk[#stk + 1] = {name = "source", src = fdisp, line = S.line, av = not a[i + 1] and {f} or S.shopt.extdebug and S.pos or nil}
  if stk[#stk].av then S.argvbase = true end
  local osrc = S.srcfile S.srcfile = fdisp
  local line = S.line
  local loops = S.loops -- (break and continue in the file reach a loop around the source, as in bash)
  S.sourcing = (S.sourcing or 0) + 1 S.xlev = (S.xlev or 0) + 1 -- (xtrace: a sourced file's commands one level deeper)
  -- (the DEBUG trap reaches a sourced file's commands only with set -T)
  local dctx = S.dbgoff if not S.opts.functrace then S.dbgoff = true X.dbgsync(S) end
  -- (return in the file, in a trap's commands too: $? as the file left it, not the status before the trap)
  -- (_ from its own words waits until it has completed: what sets a status in the file leaves _ as it was, bash)
  local ts0, pl0 = S.trapst, S.pendlast S.trapst = nil S.pendlast = nil
  local bc0 = S.bashcmd
  local ehad = S.traps.ERR
  local ok, er = pcall(X.script, S, text, f, true)
  S.trapst = ts0 S.pendlast = pl0
  if S.dbgoff ~= false then S.dbgoff = dctx end X.dbgsync(S)
  S.sourcing = S.sourcing - 1 S.xlev = S.xlev - 1
  S.loops = loops
  -- (a file given arguments under extdebug: they stay in BASH_ARGV for its RETURN trap, its frame gone, bash)
  local rav = a[i + 1] and S.shopt.extdebug and stk[#stk].av
  stk[#stk] = nil
  S.srcfile = osrc S.line = line
  -- the RETURN trap runs when a sourced file finishes (not when it exits the shell), its frame gone (bash); a return
  -- there leaves what holds the source (the function), as it would anywhere
  local vis = S.curtraced == nil or S.curtraced or S.retgen ~= S.retgen0 -- (in a function: one it sees)
  local tret
  if vis and (ok or (type(er) == "table" and er.k == "ret")) and S.traps.RETURN and S.traps.RETURN ~= "" and not S.inret then
    -- (return there without a number: the status before the trap)
    S.inret = true local sv, ots = S.st, S.trapst S.trapst = {sv, S.depth}
    local ora = S.retav if rav then S.retav = {av = rav, at = #stk} end
    -- (its $BASH_COMMAND: the source command itself, bash)
    local tp = S.trapping S.bashcmd = bc0 S.trapping = true
    S.xlev = (S.xlev or 0) + 1 local tok, te = pcall(R.eval, S, S.traps.RETURN, nil, "trap", S.line) S.xlev = S.xlev - 1
    S.inret = nil S.st = sv S.trapst = ots S.retav = ora S.trapping = tp
    if not tok and type(te) == "table" and (te.k == "exit" or te.k == "sig") then ok, er = false, te
    elseif not tok and type(te) == "table" and te.k == "ret" then tret = te end
  end
  if a[i + 1] then
    if S.pos == np or S.posset == 0 or (d0 or 0) > 0 then S.pos = sp end
    S.posset = ps0 and 0
  end
  -- (the trap's return wins over one that ended the file)
  if tret then error(tret, 0) end
  -- (an ERR trap it set is not run for its own status, as eval's)
  if S.traps.ERR ~= nil and ehad == nil then S.noerrst = true end
  if not ok then
    if type(er) == "table" and er.k == "ret" then S.bashcmd = bc0 S.st = er.n return er.n end
    error(er, 0)
  end
  return S.st
end
BB["."] = BB.source
-- f run with set -e in force, whatever tests the command it is in
function X.noexempt(S, f, ...) local ne = S.noerr S.noerr = 0 local r = table.pack(pcall(f, ...)) S.noerr = ne if not r[1] then error(r[2], 0) end return table.unpack(r, 2, r.n) end
BB.eval = function(S, a)
  if S.evalee == S.depth then S.evalee = nil return X.noexempt(S, BB.eval, S, a) end
  S.evalee = nil
  local i = noopts(S, a, "eval", "eval [arg ...]")
  if not i then return 2 end
  if not a[i] then return 0 end
  local src = concat(a, " ", i)
  S.xlev = (S.xlev or 0) + 1 -- xtrace: eval's commands one level deeper
  local l0, bc = S.line, S.bashcmd
  -- (tested: an ERR trap set before it is set again after it, whatever it did to it, bash)
  local oe = (S.noerr or 0) > 0 and S.traps.ERR
  local had = S.traps.ERR
  local ok, r = pcall(X.eval, S, src, "eval", S.line)
  S.xlev = S.xlev - 1
  if oe then S.traps.ERR = oe end
  if not ok then error(r, 0) end
  -- (an ERR trap it set is not run for its own status: one is run for a command only when it was there as that
  -- command began, bash)
  if had == nil then S.noerrst = true end
  -- (done: the eval command's own line and text again, as its ERR trap sees them, bash)
  S.line = l0
  if not S.trapping then S.bashcmd = bc end
  return r
end
BB["return"] = function(S, a)
  local n = S.st
  if S.trapst and S.trapst[2] == S.depth then n = S.trapst[1] end -- (in a trap's own commands: the status before it)
  local i = a[2] == "--" and 3 or 2
  local outside = S.depth == 0 and (S.sourcing or 0) == 0 and (S.fsubdepth or 0) == 0
  if a[i] then
    n = X.decint(a[i])
    if not n then say(S, "return: " .. a[i] .. ": numeric argument required") n = 2
      -- (posix mode: a special builtin's error, see pf; through command it still returns)
      if S.opts.posix and not S.inter and (S.incmd or 0) == 0 then return pf(S, 2) end
    elseif a[i + 1] then toomany(S, "return") end
  end
  if outside then say(S, "return: can only `return' from a function or sourced script") return pf(S, 2) end
  error({k = "ret", n = n & 255}, 0)
end
-- break/continue N: N counts enclosing loops (at least 1); outside a loop nothing happens (posix mode: silently)
local function loopctl(S, a, k)
  local name = a[1]
  local i = a[2] == "--" and 3 or 2
  if (S.loops or 0) == 0 then
    if not S.opts.posix then say(S, name .. ": only meaningful in a `for', `while', or `until' loop") end
    return 0 end
  local n = 1
  if a[i] then
    n = X.decint(a[i])
    if not n then say(S, name .. ": " .. a[i] .. ": numeric argument required") error({k = "exit", n = 2, err = true}, 0) end
    if a[i + 1] then say(S, name .. ": too many arguments") -- (bash: the command is abandoned; under -c that ends the shell)
      if S.script then error({k = "exit", n = 1, err = true}, 0) end error({k = "abort", n = 2, soft = true}, 0) end
    -- (bash then leaves every enclosing loop, which fails: R.loop)
    if n < 1 then say(S, name .. ": " .. a[i] .. ": loop count out of range") S.st = 1 error({k = "break", n = S.loops, fail = true}, 0) end
  end
  S.st = 0 R.throw(k, n)
end
BB["break"] = function(S, a) return loopctl(S, a, "break") end
BB["continue"] = function(S, a) return loopctl(S, a, "cont") end
-- times: the shell's user and system times, then its children's; milliseconds, with the locale's decimal point
function X.mins(S, x, p) local r = format("%dm%." .. (p or 3) .. "fs", math.floor(x / 60), x % 60) local rx = X.radix(S) if rx ~= "." then r = gsub(r, "%.", rx, 1) end return r end
BB.times = function(S, a)
  if not noopts(S, a, "times", "times") then return 2 end
  local u, s, cu, cs = vp.rusage()
  R.out(X.mins(S, u) .. " " .. X.mins(S, s) .. "\n" .. X.mins(S, cu) .. " " .. X.mins(S, cs) .. "\n")
  return 0
end
BB.exit = function(S, a)
  -- a signal that came before exit is taken first: its trap runs (and may exit itself), as it would have in bash
  if not S.intrap and not S.trapping then vp.settle() R.checksig(S) end
  -- a stopped job: said once, status 1, the shell goes on (bash; before the argument is looked at)
  if S.inter and R.stoppedjobs(S, S.loginsh and "logout\n" or "exit\n") then return 1 end
  -- (in a trap's own commands the status before it; in a function the trap called, the last command's)
  local n = S.intrap or (S.trapst and S.trapst[2] == S.depth and S.trapst[1]) or S.st
  local i = a[2] == "--" and 3 or 2
  if a[i] then
    n = X.decint(a[i])
    if not n then say(S, "exit: " .. a[i] .. ": numeric argument required") n = 2
      -- (bash 5.3: outside posix mode the shell goes on, status 2; in it a special builtin's error, see pf)
      if not S.opts.posix then return 2 elseif not S.inter then return pf(S, 2) end
    elseif a[i + 1] then toomany(S, "exit") end
  end
  if S.inter and (S.subdepth or 0) == 0 and not S.sub then vp.write(2, S.loginsh and "logout\n" or "exit\n") end
  X.logout(S) -- a login shell's ~/.bash_logout, before the EXIT trap
  -- bash runs the EXIT trap where exit is called: the trap still sees the active functions' locals
  -- (PIPESTATUS there: the last command's before exit, bash)
  if S.traps[0] and S.traps[0] ~= "" and not S.intrap then R.exitundo(S) S.pipestatus = S.pipestatus or {S.st} S.st = n & 255 n = R.runexit(S) end
  error({k = "exit", n = n & 255}, 0)
end

-- type, command, caller -----------------------------------------------------------------------------
local KEYWORDS = {} for w in ("if then else elif fi case esac for select while until do done in function time { } ! [[ ]] coproc"):gmatch("%S+") do KEYWORDS[w] = true end
-- aliases count only while they are expanded (shopt expand_aliases, on in an interactive shell)
local function aliasvis(S) local sh = S.shopt return S.aliases and (sh.expand_aliases or (S.inter and sh.expand_aliases == nil)) end
-- A match in the current directory shadows the hashed path only for this lookup.
function X.checkdot(h, n)
  if h.chkdot and not h.set then
    local q = "./" .. n
    local s = vp.stat(q)
    if s and s.type == "f" and vp.access(q, "x") then return {p = q} end
  elseif h.rel and not h.set then
    local s = vp.stat(h.p)
    if not s or s.type ~= "f" or not vp.access(h.p, "x") then return nil end
  end
  return h
end
local function kindof(S, n, nofunc)
  if (not nofunc or nofunc == "f") and aliasvis(S) and S.aliases[n] then return "alias", S.aliases[n] end
  if KEYWORDS[n] then return "keyword" end
  if not nofunc and S.funcs[n] and not (S.opts.posix and (X.PSPECIAL[n] or find(n, "/", 1, true))) then return "function" end
  if (BB[n] or B[n]) and not (S.bdisabled and S.bdisabled[n]) then return "builtin" end
  local h = not find(n, "/", 1, true) and opton(S, "hashall") and S.hashed and S.hashed.A[n]
  if h then h.hits = h.hits + 1 h = X.checkdot(h, n) end
  if h then return "file", X.hshow(h), true end
  if R.luacmd[n] or vp.isapplet(n) then
    local p = R.get(S, "PATH") == nil and X.bwhich(S, n) or R.which(S, n)
    if p then return "file", p end
  end
  local p = X.bwhich(S, n)
  if p then return "file", p end
end
BB.type = function(S, a)
  local i = 2
  local fl = {}
  -- (-type, -path and -all: the old long forms, which bash still takes)
  local long = {["-type"] = "t", ["-path"] = "p", ["-all"] = "a", ["--type"] = "t", ["--path"] = "p", ["--all"] = "a"}
  while a[i] and match(a[i], "^%-.") and a[i] ~= "--" do
    if long[a[i]] then local c = long[a[i]] if c == "t" then fl.p = nil elseif c == "p" then fl.t = nil end fl[c] = true
    else for c in sub(a[i], 2):gmatch(".") do
      if not find("afptP", c, 1, true) then say(S, "type: -" .. c .. ": invalid option") vp.write(2, "type: usage: type [-afptP] name [name ...]\n") return 2 end
      if c == "t" then fl.p = nil elseif c == "p" or c == "P" then fl.t = nil end -- (-t and -p/-P: the last counts; -P then -t: a file's kind)
      fl[c] = true end end
    i = i + 1 end
  if a[i] == "--" then i = i + 1 end
  local st = 0
  local function show(n, k, v, hashed)
    if fl.t then out(k .. "\n")
    elseif fl.p or fl.P then if k == "file" then out(v .. "\n") end
    elseif k == "alias" then out(n .. " is aliased to `" .. v .. "'\n")
    elseif k == "keyword" then out(n .. " is a shell keyword\n")
    elseif k == "function" then out(n .. " is a function\n" .. X.fhead(n) .. ((S.ftext or {})[n] or "{ \n    :\n}") .. "\n")
    elseif k == "builtin" then out(n .. " is a " .. ((S.opts.posix and X.PSPECIAL[n]) and "special " or "") .. "shell builtin\n")
    elseif hashed then out(n .. " is hashed (" .. v .. ")\n")
    elseif S.opts.posix and sub(v, 1, 1) ~= "/" and not find(n, "/", 1, true) then out(n .. " is " .. gsub((S.cwd or vp.getcwd()), "/$", "") .. "/" .. v .. "\n") -- (a relative PATH entry; so in posix mode)
    else out(n .. " is " .. v .. "\n") end
  end
  for j = i, #a do
    local n = a[j]
    local found = false
    if fl.a then -- every meaning: alias, keyword, function, builtin, then each executable on PATH
      if not fl.P then
        if aliasvis(S) and S.aliases[n] then show(n, "alias", S.aliases[n]) found = true end -- (-f leaves functions out, not aliases)
        if KEYWORDS[n] then show(n, "keyword") found = true end
        -- (posix mode: a special builtin before a function, in the order a command is found, bash)
        local bi = (BB[n] or B[n]) and not (S.bdisabled and S.bdisabled[n])
        local sp = bi and S.opts.posix and X.PSPECIAL[n]
        if sp then show(n, "builtin") found = true end
        if not fl.f and S.funcs[n] then show(n, "function") found = true end
        if bi and not sp then show(n, "builtin") found = true end
      end
      local h = fl.P and not find(n, "/", 1, true) and S.hashed and S.hashed.A[n] -- (-P: the hashed one first)
      if h then h = X.checkdot(h, n) end
      if h then show(n, "file", X.hshow(h)) end -- (shown, then PATH's again; the status is PATH's)
      for _, p in ipairs(X.pathall(S, n)) do show(n, "file", p) found = true end
    else
      local k, v, hashed = kindof(S, n, fl.f and "f")
      if fl.P and not hashed then local h = not find(n, "/", 1, true) and S.hashed and S.hashed.A[n]
        if h then h = X.checkdot(h, n) end
        k, v, hashed = "file", h and X.hshow(h) or X.bwhich(S, n), false if not v then k = nil end end
      if k then show(n, k, v, hashed) found = true end
    end
    if not found then
      if not fl.t and not fl.p and not fl.P then say(S, "type: " .. n .. ": not found") end
      st = 1
    end
  end
  return st
end
BB.command = function(S, a)
  local v, V, p = false, false, false
  local opts, i = X.getopt(S, a, 2, "pvV", "command [-pVv] command [arg ...]")
  if not opts then return i end
  for _, o in ipairs(opts) do local c = o[1] -- (the last of -v and -V counts)
    if c == "v" then v, V = true, false elseif c == "V" then V, v = true, false else p = true end end
  -- -p: names are looked up in the standard PATH (glibc's confstr(_CS_PATH)); what runs keeps the shell's PATH
  local opath
  local function stdpath() opath = S.vars.PATH or false S.vars.PATH = {v = "/bin:/usr/bin", x = opath and opath.x} end
  local function back() if opath ~= nil then S.vars.PATH = opath or nil opath = nil end end
  if v or V then
    if p then stdpath() local ok, r = pcall(BB.command, S, {"command", V and "-V" or "-v", table.unpack(a, i)}) back()
      if not ok then error(r, 0) end return r end
    local st, found = 0, false -- success when any name is found
    for j = i, #a do
      local n = a[j]
      local k, x, h = kindof(S, n)
      if k then found = true end
      if not k then st = 1 if V then say(S, "command: " .. n .. ": not found") end
      elseif V then
        if k == "alias" then out(n .. " is aliased to `" .. x .. "'\n") elseif k == "keyword" then out(n .. " is a shell keyword\n")
        elseif k == "function" then out(n .. " is a function\n" .. X.fhead(n) .. ((S.ftext or {})[n] or "{ \n    :\n}") .. "\n") -- (with its text, as type shows it)
        elseif k == "builtin" then out(n .. " is a " .. ((S.opts.posix and X.PSPECIAL[n]) and "special " or "") .. "shell builtin\n")
        elseif h then out(n .. " is hashed (" .. x .. ")\n")
        elseif sub(x, 1, 1) ~= "/" and not find(n, "/", 1, true) then out(n .. " is " .. gsub((S.cwd or vp.getcwd()), "/$", "") .. "/" .. gsub(x, "^%./", "") .. "\n") -- found by a relative PATH entry
        else out(n .. " is " .. x .. "\n") end
      else
        if k == "alias" then out("alias " .. n .. "=" .. X.quote(x) .. "\n") elseif k == "file" then out(x .. "\n") else out(n .. "\n") end
      end
    end
    return found and 0 or st
  end
  if not a[i] then return 0 end
  local argv = table.move(a, i, #a, 1, {})
  if p and not find(argv[1], "/", 1, true) then
    -- (the standard PATH searched, the hash table not looked at, bash)
    local hs = S.hashed S.hashed = nil
    stdpath() local kind, impl = R.resolve(S, argv[1], true) local path = X.bwhich(S, argv[1]) back()
    -- (what it finds replaces what was hashed, bash)
    S.hashed = hs if hs and path and hs.A[argv[1]] then hs.A[argv[1]] = nil X.adel(hs, argv[1]) end
    if kind == "external" and path then impl = path end
    if kind == "external" or (kind == "lua" or kind == "applet") and path then return R.exec(S, argv, nil, true, {kind, impl, path, check = true}) end
    -- (not found: command_not_found_handle, when there is one, runs for it, bash)
    if not kind and S.funcs.command_not_found_handle then stdpath() local ok, r = pcall(R.exec, S, argv, nil, "util") back() if not ok then error(r, 0) end return r end
    if not kind then say(S, (find(argv[1], "[%c\127]") and X.quote(argv[1]) or argv[1]) .. ": command not found") return 127 end
  end
  -- below command, a syntax error of eval does not end a posix-mode shell (command eval 'eval ")"'); other errors do
  S.incmd = (S.incmd or 0) + 1 S.xtdone = true -- (traced once, as command's own)
  local ok, r = pcall(R.exec, S, argv, nil, true)
  S.incmd = S.incmd - 1
  if not ok then error(r, 0) end
  return r
end
BB.builtin = function(S, a)
  if a[2] == "--" then table.remove(a, 2) -- (a copy: argv is ours)
  elseif a[2] and match(a[2], "^%-.") then say(S, "builtin: " .. sub(a[2], 1, 2) .. ": invalid option") vp.write(2, "builtin: usage: builtin [shell-builtin [arg ...]]\n") return 2 end
  if not a[2] then return 0 end
  -- a builtin disabled by enable -n is not one (bash as built by default; a build with DISABLED_BUILTINS runs it)
  local f = not (S.bdisabled and S.bdisabled[a[2]]) and (BB[a[2]] or B[a[2]])
  if not f then say(S, "builtin: " .. a[2] .. ": not a shell builtin") return 1 end
  -- (eval or . reached so: set -e holds in what they run even when tested: evalee, bash)
  if a[2] == "eval" or a[2] == "." or a[2] == "source" then S.evalee = S.depth end
  return R.exec(S, table.move(a, 2, #a, 1, {}), nil, true, {"builtin", f}) -- authorized as that builtin
end
-- unalias [-a] name ...: no name (nor -a) is a usage error
BB.unalias = function(S, a)
  local i, all = 2, false
  while a[i] and match(a[i], "^%-.") do
    if a[i] == "--" then i = i + 1 break end
    for c in sub(a[i], 2):gmatch(".") do if c == "a" then all = true
      else say(S, "unalias: -" .. c .. ": invalid option") vp.write(2, "unalias: usage: unalias [-a] name [name ...]\n") return 2 end end
    i = i + 1
  end
  if all then return B.unalias(S, {"unalias", "-a"}) end
  if not a[i] then vp.write(2, "unalias: usage: unalias [-a] name [name ...]\n") return 2 end
  return B.unalias(S, {"unalias", "--", table.unpack(a, i)})
end
-- getopts with a name that is no identifier: the options are still taken (OPTIND, OPTARG), then the name refused
BB.getopts = function(S, a)
  -- its own options: none (-- may stand before the optstring)
  if a[2] == "--" then a = {a[1], table.unpack(a, 3)}
  elseif a[2] and match(a[2], "^%-.") and a[2] ~= "--help" then
    say(S, "getopts: " .. sub(a[2], 1, 2) .. ": invalid option") vp.write(2, "getopts: usage: getopts optstring name [arg ...]\n") return 2 end
  -- OPTIND below 1 or no number: the parse starts again
  local oi = R.get(S, "OPTIND")
  if oi ~= nil then local v = tointeger(tonumber(oi)) if not v or v < 1 then S.vars.OPTIND = {v = "1"} end end
  local n = a[3]
  if n and not isname(n) then
    local b = {"getopts", a[2], "_dsh_getopts_"} for k = 4, #a do b[#b + 1] = a[k] end
    local had = S.vars._dsh_getopts_ S.vars._dsh_getopts_ = nil
    pcall(B.getopts, S, b) S.vars._dsh_getopts_ = had
    say(S, "getopts: `" .. n .. "': not a valid identifier") return 1
  end
  return B.getopts(S, a)
end
BB.caller = function(S, a)
  local s = S.fstack or {}
  if #s == 0 and S.nofile then return 1 end -- (bash -c, a script on standard input: no frame, whatever the operand)
  local use = "caller: usage: caller [expr]\n"
  local i = a[2] == "--" and 3 or 2
  local x = a[i]
  if i == 2 and x and match(x, "^%-.") then say(S, "caller: " .. sub(x, 1, 2) .. ": invalid option") vp.write(2, use) return 2 end
  local n = x and match(x, "^%s*[-+]?%d+%s*$") and tointeger(tonumber(x))
  if x and not n then say(S, "caller: " .. x .. ": invalid number") vp.write(2, use) return 2 end
  local fnames = X.DYNA.FUNCNAME(S, true)
  local srcs = X.DYNA.BASH_SOURCE(S)
  local lines = X.DYNA.BASH_LINENO(S)
  if not n then
    if #s == 0 then if S.nofile then return 1 end out("0 NULL\n") return 0 end -- (bash -c: nothing)
    out(lines[1] .. " " .. (srcs[2] or "NULL") .. "\n") return 0
  end
  if n < 0 or n >= #lines - 1 then return 1 end
  out(lines[n + 1] .. " " .. (fnames[n + 2] or "main") .. " " .. (srcs[n + 2] or "") .. "\n")
  return 0
end
-- kill: bash's -l/-L and signal names (RTMIN+n); the rest is the runtime's. Posix mode takes no SIG prefix; a
-- target that is no pid or no job is reported there without failing the command (bash)
local function ksig(S, x)
  if S.opts.posix and match(x, "^[sS][iI][gG]") then return nil end
  if match(x, "^%+?%d+$") then local n = tonumber(x) if n > 64 then return nil end return n end
  return sigkey(x)
end
BB.kill = function(S, a)
  if a[2] == "-l" or a[2] == "-L" then
    if not a[3] then
      -- (posix mode: kill -l gives the names on one line)
      if S.opts.posix and a[2] == "-l" then local o = {} for n = 1, 64 do if SIGN[n] then o[#o + 1] = SIGN[n] end end out(concat(o, " ") .. "\n") return 0 end
      siglist() return 0 end
    local st = 0
    for i = (a[3] == "--" and a[4]) and 4 or 3, #a do local x = a[i]
      if match(x, "^%+?%d+$") then local n = tonumber(x) if n > 128 then n = n - 128 end
        if n == 0 then out("EXIT\n") elseif SIGN[n] then out(SIGN[n] .. "\n") else say(S, "kill: " .. x .. ": invalid signal specification") st = 1 end
      else local k = ksig(S, x) local u = string.upper(x) local ps = ({DEBUG = 65, ERR = 66, RETURN = 67})[u] -- (trap's own names have numbers past the signals in bash)
        if type(k) == "number" then out(k .. "\n") elseif ps then out(ps .. "\n") else say(S, "kill: " .. x .. ": invalid signal specification") st = 1 end end end
    return st end
  -- the signal: -s SIG / -sSIG, -n NUM / -nNUM (again after another, the last counts), or -SIG first
  local sig, i = nil, 2
  while a[i] do
    local x = a[i]
    local o, rest = sub(x, 1, 2), sub(x, 3)
    if (o == "-s" or o == "-n") and (rest == "" or not ksig(S, sub(x, 2))) then
      local v = rest ~= "" and rest or a[i + 1]
      if v == nil then say(S, "kill: " .. o .. ": option requires an argument") return 1 end
      local k = ksig(S, v) if type(k) ~= "number" then say(S, "kill: " .. v .. ": invalid signal specification") return 1 end
      sig = "-" .. k i = i + (rest ~= "" and 1 or 2)
    elseif i == 2 and match(x, "^%-.") and x ~= "--" then
      local k = ksig(S, sub(x, 2)) if type(k) ~= "number" then say(S, "kill: " .. sub(x, 2) .. ": invalid signal specification") return 1 end
      sig = "-" .. k i = 3
    else break end
  end
  if a[i] == "--" then i = i + 1 end
  if not a[i] then vp.write(2, "kill: usage: kill [-s sigspec | -n signum | -sigspec] pid | jobspec ... or kill -l [sigspec]\n") return 2 end
  -- the status: bash's default, 0 when any target was signalled; posix mode, 1 when a pid failed (a job or word
  -- that failed does not count)
  local st, any = 0, false
  for k = i, #a do
    local r = B.kill(S, sig and {"kill", sig, "--", a[k]} or {"kill", "--", a[k]})
    if r == 0 then any = true
    elseif S.opts.posix then if match(a[k], "^%-?%d+$") then st = r end
    else st = r end
  end
  if not S.opts.posix and any then return 0 end
  return st
end
-- disown [-ar] [-h] [jobspec ... | pid ...]: the jobs leave the table (-h: they stay, but get no SIGHUP when the shell ends)
BB.disown = function(S, a)
  local i, o = 2, {}
  while a[i] and match(a[i], "^%-.") and a[i] ~= "--" do
    for c in sub(a[i], 2):gmatch(".") do if c == "a" or c == "r" or c == "h" then o[c] = true else say(S, "disown: -" .. c .. ": invalid option") vp.write(2, "disown: usage: disown [-h] [-ar] [jobspec ... | pid ...]\n") return 2 end end
    i = i + 1 end
  if a[i] == "--" then i = i + 1 end
  local sel, st = {}, 0
  if a[i] then
    for k = i, #a do local x, j = a[k]
      local x0 = x
      if not match(x, "^%%") and not match(x, "^%d+$") then say(S, "disown: warning: " .. x .. ": job specification requires leading `%'") x = "%" .. x end
      if match(x, "^%%") then j = R.jobspec(S, x, nil, "disown") else local id = tonumber(x) for _, y in ipairs(S.jobs) do if y.id == id then j = y end end end
      -- (each leaves the table in its turn: named again, it is no job, bash)
      if j then if o.h then j.nohup = true else for q, y in ipairs(S.jobs) do if y == j then table.remove(S.jobs, q) R.bx.disowned(S, j) break end end end
      else say(S, "disown: " .. x0 .. ": no such job") st = 1 end end
  elseif o.a or o.r then for _, j in ipairs(S.jobs) do if not o.r or (not j.st and not vp.stopped(j.id)) then sel[#sel + 1] = j end end
  else local j = R.jobspec(S, "%+") if not j then say(S, "disown: current: no such job") return 1 end sel[1] = j end
  for _, j in ipairs(sel) do if o.h then j.nohup = true else for k, y in ipairs(S.jobs) do if y == j then table.remove(S.jobs, k) R.bx.disowned(S, j) break end end end end
  return st
end
-- a disowned job's pid: `wait PID` returns 0 at once, without a diagnostic (bash; its status is no longer kept)
function R.bx.disowned(S, j) local d = S.disowned or {} S.disowned = d d[j.id] = true end
-- programmable completion's builtins: compgen generates what bash would (scripts use it to list functions,
-- variables, words), complete keeps specifications and prints them as bash does, compopt changes their options.
-- Nothing completes on TAB from them here: that is the interactive frontend's business
local CGBUILTINS = {".", ":", "[", "alias", "bg", "bind", "break", "builtin", "caller", "cd", "command", "compgen", "complete",
  "compopt", "continue", "declare", "dirs", "disown", "echo", "enable", "eval", "exec", "exit", "export", "false", "fc", "fg",
  "getopts", "hash", "help", "history", "jobs", "kill", "let", "local", "logout", "mapfile", "popd", "printf", "pushd", "pwd",
  "read", "readarray", "readonly", "return", "set", "shift", "shopt", "source", "suspend", "test", "times", "trap", "true",
  "type", "typeset", "ulimit", "umask", "unalias", "unset", "wait"}
X.CGBUILTINS = CGBUILTINS
local CGKEYWORDS = {"if", "then", "else", "elif", "fi", "case", "esac", "for", "select", "while", "until", "do", "done", "in",
  "function", "time", "{", "}", "!", "[[", "]]", "coproc"}
X.CGKEYWORDS = CGKEYWORDS
-- the builtins by name (completion at the prompt)
function X.cgnames() local o = {} for _, n in ipairs(CGBUILTINS) do o[n] = "builtin" end return o end
local CGHELP = {"!", "%", "(( ... ))", ".", ":", "[", "[[ ... ]]", "alias", "bg", "bind", "break", "builtin", "caller", "case",
  "cd", "command", "compgen", "complete", "compopt", "continue", "coproc", "declare", "dirs", "disown", "echo", "enable", "eval",
  "exec", "exit", "export", "false", "fc", "fg", "for", "for ((", "function", "getopts", "hash", "help", "history", "if", "jobs",
  "kill", "let", "local", "logout", "mapfile", "popd", "printf", "pushd", "pwd", "read", "readarray", "readonly", "return",
  "select", "set", "shift", "shopt", "source", "suspend", "test", "time", "times", "trap", "true", "type", "typeset", "ulimit",
  "umask", "unalias", "unset", "until", "variables", "wait", "while", "{ ... }"}
-- the actions: by letter, and every one in the order bash generates and (for those without a letter) prints them
local CGLETTER = {a = "alias", b = "builtin", c = "command", d = "directory", e = "export", f = "file", g = "group", j = "job",
  k = "keyword", s = "service", u = "user", v = "variable"}
local CGLETTERS = "abcdefgjksuv"
local CGACTIONS = {"alias", "arrayvar", "binding", "builtin", "command", "directory", "disabled", "enabled", "export", "file",
  "function", "group", "helptopic", "hostname", "job", "keyword", "running", "service", "setopt", "shopt", "signal", "stopped",
  "user", "variable"}
local CGACTION = {} for _, n in ipairs(CGACTIONS) do CGACTION[n] = true end
local CGOPTS = {"bashdefault", "default", "dirnames", "filenames", "noquote", "nosort", "nospace", "plusdirs"}
local CGOPT = {} for _, n in ipairs(CGOPTS) do CGOPT[n] = true end
-- -D, -E and -I are kept among the commands under names no command has (they list in the same table order)
local CGSPECIAL = {D = "_DefaultCmD_", E = "_EmptycmD_", I = "_InitialWorD_"}
local CGSHOWN = {_DefaultCmD_ = "-D", _EmptycmD_ = "-E", _InitialWorD_ = "-I"}

local function cgsignals()
  local o = {"EXIT"} for n = 1, 64 do if SIGN[n] then o[#o + 1] = "SIG" .. SIGN[n] elseif n == 32 or n == 33 then o[#o + 1] = "SIGJUNK(" .. n .. ")" end end
  o[#o + 1] = "DEBUG" o[#o + 1] = "ERR" o[#o + 1] = "RETURN" return o
end
-- the first field of each line of a file (comments and blank lines skipped); all of a hosts line's names
local function cgfile(path, all, sep)
  local o, text = {}, R.source(R.cur, path) if not text then return o end
  for l in text:gmatch("([^\n]*)\n?") do l = gsub(l, "#.*", "")
    if sep then local n = match(l, "^([^" .. sep .. "]+)") if n then o[#o + 1] = n end
    elseif all then local k = 0 for w in l:gmatch("%S+") do k = k + 1 if k > 1 or not find(w, "^%d") then o[#o + 1] = w end end -- (an address is passed over when it starts with a digit, as bash does: ::1 and ff02::1 are names to it)
    else local n = match(l, "^(%S+)") if n then o[#o + 1] = n end end end
  return o
end
local function sortedkeys(t, keep) local o = {} for k, v in pairs(t or {}) do if not keep or keep(k, v) then o[#o + 1] = k end end sort(o) return o end
local function isset(r) return r and (r.v ~= nil or (r.a and next(r.a)) or (r.A and next(r.A))) and true or false end
-- files (and with d only directories) matching word: in directory order, . and .. only for a word whose last part
-- starts with a dot, ~/ kept as written
local function cgfiles(S, word, d, exec)
  local shown, real = word, word
  if sub(word, 1, 2) == "~/" then local h = scalar(S, "HOME") or vp.homedir() or "" real = h .. sub(word, 2) end
  local dir, base = match(real, "^(.*/)([^/]*)$") if not dir then dir, base = "", real end
  local sdir = sub(shown, 1, #shown - #base)
  local cwd = S.cwd or vp.getcwd()
  local list = vp.readdir(dir == "" and cwd or (sub(dir, 1, 1) == "/" and dir or cwd .. "/" .. dir)) or {}
  local o = {}
  for _, n in ipairs(list) do
    if sub(n, 1, #base) == base and ((n ~= "." and n ~= "..") or sub(base, 1, 1) == ".") then
      local p = dir .. n if sub(p, 1, 1) ~= "/" then p = cwd .. "/" .. p end
      local st = vp.stat(p) local isd = st and st.type == "d"
      if (not d or isd) and (not exec or isd or vp.access(p, "x")) then o[#o + 1] = sdir .. n end end end
  return o
end
local function cgprefix(list, word) local o = {} for _, n in ipairs(list) do if sub(n, 1, #word) == word then o[#o + 1] = n end end return o end
local CGGEN = {
  alias = function(S, w) return cgprefix(sortedkeys(S.aliases), w) end,
  arrayvar = function(S, w) return cgprefix(sortedkeys(S.vars, function(_, r) return (r.a or r.A) and (isset(r) or not r.decl) end), w) end,
  binding = function() return {} end,
  builtin = function(S, w) return cgprefix(CGBUILTINS, w) end,
  enabled = function(S, w) return cgprefix(CGBUILTINS, w) end,
  disabled = function() return {} end,
  directory = function(S, w) return cgfiles(S, w, true) end,
  export = function(S, w) return cgprefix(sortedkeys(S.vars, function(_, r) return r.x and isset(r) end), w) end,
  file = function(S, w) return cgfiles(S, w) end,
  ["function"] = function(S, w) return cgprefix(sortedkeys(S.funcs), w) end,
  group = function(S, w) return cgprefix(cgfile("/etc/group", false, ":"), w) end,
  user = function(S, w) return cgprefix(cgfile("/etc/passwd", false, ":"), w) end,
  helptopic = function(S, w) return cgprefix(CGHELP, w) end,
  hostname = function(S, w) local f = scalar(S, "HOSTFILE") return cgprefix(cgfile(f and f ~= "" and f or "/etc/hosts", true), w) end,
  keyword = function(S, w) return cgprefix(CGKEYWORDS, w) end,
  service = function(S, w) local f = vp.stat("/etc/services") and "/etc/services" or "/usr/etc/services" return cgprefix(cgfile(f), w) end,
  setopt = function(S, w) return cgprefix(LONGO, w) end,
  shopt = function(S, w) return cgprefix(SHOPTS, w) end,
  signal = function(S, w) return cgprefix(cgsignals(), w) end,
  variable = function(S, w) return X.varnames(S, w) end,
}
local function cgjobs(S, w, want) local o = {}
  for _, j in ipairs(S.jobs or {}) do local stopped = not j.st and vp.stopped(j.id) local done = j.st ~= nil
    if want == "job" or (want == "running" and not stopped and not done) or (want == "stopped" and stopped) then
      local n = match(j.text or "", "^%s*(%S+)") if n and sub(n, 1, #w) == w then o[#o + 1] = n end end end
  return o end
CGGEN.job = function(S, w) return cgjobs(S, w, "job") end
CGGEN.running = function(S, w) return cgjobs(S, w, "running") end
CGGEN.stopped = function(S, w) return cgjobs(S, w, "stopped") end
-- commands: aliases, keywords, functions, builtins, then each PATH directory's executables in directory order (a
-- name found twice is listed twice); a word with a slash: executables and directories by path
CGGEN.command = function(S, w)
  if find(w, "/", 1, true) then return cgfiles(S, w, false, true) end
  local o = {}
  for _, g in ipairs({"alias", "keyword", "function", "builtin"}) do for _, n in ipairs(CGGEN[g](S, w)) do
    if not (g == "builtin" and S.bdisabled and S.bdisabled[n]) then o[#o + 1] = n end end end
  for d in ((scalar(S, "PATH") or "") .. ":"):gmatch("([^:]*):") do d = R.tildepath(S, d) d = d == "" and "." or d
    for _, n in ipairs(vp.readdir(d) or {}) do if n ~= "." and n ~= ".." and sub(n, 1, #w) == w then local p = d .. "/" .. n local st = vp.stat(p)
      if st and st.type ~= "d" and vp.access(p, "x") then o[#o + 1] = n end end end end
  return o
end

-- the options complete and compgen share: a spec {opts = {}, acts = {}, G, W, P, S, X, F, C}
local function cgusage(S, name)
  if name == "compgen" then vp.write(2, "compgen: usage: compgen [-V varname] [-abcdefgjksuv] [-o option] [-A action] [-G globpat] [-W wordlist] [-F function] [-C command] [-X filterpat] [-P prefix] [-S suffix] [word]\n")
  else vp.write(2, "complete: usage: complete [-abcdefgjksuv] [-pr] [-DEI] [-o option] [-A action] [-G globpat] [-W wordlist] [-F function] [-C command] [-X filterpat] [-P prefix] [-S suffix] [name ...]\n") end
  return 2
end
local function cgparse(S, a, name)
  local sp, fl, i = {opts = {}, acts = {}}, {}, 2
  local takes = {o = true, A = true, G = true, W = true, F = true, C = true, X = true, P = true, S = true, V = name == "compgen"}
  local flags = name == "compgen" and "" or "prDEI"
  while a[i] and match(a[i], "^%-.") do
    local x = a[i] if x == "--" then i = i + 1 break end
    local k = 2
    while k <= #x do local c = sub(x, k, k)
      if takes[c] then local v = sub(x, k + 1) if v == "" then i = i + 1 v = a[i] end
        if v == nil then say(S, name .. ": -" .. c .. ": option requires an argument") return nil, cgusage(S, name) end
        if c == "o" then if not CGOPT[v] then say(S, name .. ": " .. v .. ": invalid option name") return nil, 2 end sp.opts[v] = true
        elseif c == "A" then if not CGACTION[v] then say(S, name .. ": " .. v .. ": invalid action name") return nil, 2 end sp.acts[v] = true
        elseif c == "V" then fl.V = v else sp[c] = v end
        k = #x + 1
      elseif CGLETTER[c] then sp.acts[CGLETTER[c]] = true k = k + 1
      elseif find(flags, c, 1, true) then fl[c] = true k = k + 1
      else say(S, name .. ": -" .. c .. ": invalid option") return nil, cgusage(S, name) end end
    i = i + 1 end
  return sp, fl, i
end
local function sq(s) return "'" .. gsub(s, "'", "'\\''") .. "'" end
local function cgshow(name, sp)
  local o = {"complete"}
  for _, n in ipairs(CGOPTS) do if sp.opts[n] then o[#o + 1] = "-o " .. n end end
  for k = 1, #CGLETTERS do local c = sub(CGLETTERS, k, k) if sp.acts[CGLETTER[c]] then o[#o + 1] = "-" .. c end end
  for _, n in ipairs(CGACTIONS) do local lettered = false for _, v in pairs(CGLETTER) do if v == n then lettered = true end end
    if sp.acts[n] and not lettered then o[#o + 1] = "-A " .. n end end
  for _, c in ipairs({"G", "W", "P", "S", "X", "C"}) do if sp[c] then o[#o + 1] = "-" .. c .. " " .. sq(sp[c]) end end
  if sp.F then o[#o + 1] = "-F " .. X.xq(sp.F) end
  o[#o + 1] = CGSHOWN[name] or X.xq(name)
  return concat(o, " ") .. "\n"
end
local function cgtable(S) local t = S.compspecs if not t then t = {A = {}, K = {}, Hnb = 512} S.compspecs = t end return t end

BB.complete = function(S, a)
  local sp, fl, i = cgparse(S, a, "complete") if not sp then return fl end
  local names = {} for k = i, #a do names[#names + 1] = a[k] end
  for _, c in ipairs({"D", "E", "I"}) do if fl[c] then names = {CGSPECIAL[c]} break end end
  local made = S.compspecs ~= nil -- (bash: before any spec was ever made, -r of one is no error)
  local t, st = cgtable(S), 0
  local defines = next(sp.opts) or next(sp.acts) or sp.G or sp.W or sp.P or sp.S or sp.X or sp.F or sp.C
  if not made and (fl.r or fl.p or #names == 0 and not defines) then S.compspecs = nil end -- (looking and removing make none)
  if fl.r and not fl.p then -- (-p first)
    if #names == 0 then t.A, t.K, t.H = {}, {}, nil return 0 end
    for _, n in ipairs(names) do if t.A[n] then X.aput(t.A, n, nil) X.adel(t, n) elseif made then say(S, "complete: " .. n .. ": no completion specification") st = 1 end end
    return st end
  if fl.p or (#names == 0 and not defines) then
    if #names == 0 then for _, n in ipairs(X.aorder(t)) do out(cgshow(n, t.A[n])) end return 0 end
    for _, n in ipairs(names) do if t.A[n] then out(cgshow(n, t.A[n])) else say(S, "complete: " .. n .. ": no completion specification") st = 1 end end
    return st end
  if #names == 0 then return cgusage(S, "complete") end
  for _, n in ipairs(names) do X.aput(t.A, n, sp) X.akey(t, n) end
  return 0
end
BB.compopt = function(S, a)
  local i, on, off, fl = 2, {}, {}, {}
  while a[i] and match(a[i], "^[-+].") do local x = a[i] if x == "--" then i = i + 1 break end
    if x == "-o" or x == "+o" or match(x, "^[-+]o.") then -- (the name attached or apart)
      local v if #x > 2 then v = sub(x, 3) i = i + 1 else v = a[i + 1] i = i + 2 end
      if not v or not CGOPT[v] then say(S, "compopt: " .. tostring(v) .. ": invalid option name") return 2 end
      if sub(x, 1, 1) == "-" then on[v] = true else off[v] = true end
    elseif CGSPECIAL[sub(x, 2)] and sub(x, 1, 1) == "-" then fl[sub(x, 2)] = true i = i + 1
    else say(S, "compopt: " .. x .. ": invalid option") say(S, "compopt: usage: compopt [-o|+o option] [-DEI] [name ...]") return 2 end end
  -- -D, -E or -I (one, in that order) and no names; else the names
  local names = {} for _, c in ipairs({"D", "E", "I"}) do if fl[c] then names[1] = CGSPECIAL[c] break end end
  if #names == 0 then for k = i, #a do names[#names + 1] = a[k] end end
  if #names == 0 then say(S, "compopt: not currently executing completion function") return 1 end
  local t, st = cgtable(S), 0
  for _, n in ipairs(names) do local sp = t.A[n]
    if not sp then say(S, "compopt: " .. n .. ": no completion specification") st = 1
    else local o = {} for k in pairs(sp.opts) do o[k] = true end for k in pairs(on) do o[k] = true end for k in pairs(off) do o[k] = nil end
      local c = {} for k, v in pairs(sp) do c[k] = v end c.opts = o X.aput(t.A, n, c) end end
  return st
end
-- -W's words: split at IFS characters outside quotes, then expanded as the words of a command are (braces, ~,
-- parameters, $( ), splitting), without pathname expansion, the shell's operators taken as text
local function cgwords(S, w)
  local ifs = scalar(S, "IFS") if ifs == nil then ifs = " \t\n" end
  local o, k, q = {}, 1, nil
  while k <= #w do local c = sub(w, k, k)
    if q == "'" then o[#o + 1] = c if c == "'" then q = nil end
    elseif c == "\\" then if k < #w then o[#o + 1] = sub(w, k, k + 1) end k = k + 1
    elseif q == '"' then o[#o + 1] = c if c == '"' then q = nil end
    elseif c == "'" or c == '"' then q = c o[#o + 1] = c
    elseif c == "$" and sub(w, k + 1, k + 1) == "(" then -- $( ... ) as written (its own quoting inside)
      local d, j = 0, k + 1 while j <= #w do local e = sub(w, j, j) if e == "(" then d = d + 1 elseif e == ")" then d = d - 1 if d == 0 then break end end j = j + 1 end
      o[#o + 1] = sub(w, k, j) k = j
    elseif ifs ~= "" and find(ifs, c, 1, true) then o[#o + 1] = " "
    elseif find(";&|<>() \t\n", c, 1, true) then o[#o + 1] = "\\" .. c
    else o[#o + 1] = c end
    k = k + 1 end
  if q then o[#o + 1] = q end
  local nm = "__dsh_cgw" local ng = S.opts.noglob S.opts.noglob = true
  local ok, e = pcall(X.eval, S, nm .. "=(" .. concat(o) .. ")", "compgen")
  S.opts.noglob = ng
  local r = S.vars[nm] S.vars[nm] = nil
  if not ok then error(e, 0) end
  local l = {} if r and r.a then for _, ix in ipairs(X.akeys(r.a)) do l[#l + 1] = r.a[ix] end end
  return l
end
-- The initial quote introduces the completion word. Remove it first, then
-- dequote the remaining text without expansion or evaluation.
local function cgdequote(w)
  local first = sub(w, 1, 1)
  local r, q, i = {}, nil, (first == "'" or first == '"') and 2 or 1
  while i <= #w do local c = sub(w, i, i)
    if c == "\\" and q ~= "'" then
      local nextc = sub(w, i + 1, i + 1)
      if q == '"' and (nextc == "" or not find('$`"\\\n', nextc, 1, true)) then r[#r + 1] = c
      elseif i < #w then i = i + 1 r[#r + 1] = nextc end
    elseif c == q then q = nil
    elseif not q and (c == "'" or c == '"') then q = c
    else r[#r + 1] = c end
    i = i + 1
  end
  return concat(r)
end
BB.compgen = function(S, a)
  local sp, fl, i = cgparse(S, a, "compgen") if not sp then return fl end
  local word = a[i] or ""
  local prefix = cgdequote(word)
  local gen = sp.G or sp.W or sp.F or sp.C or next(sp.acts) or next(sp.opts)
  local o = {}
  local function add(l) for _, n in ipairs(l) do o[#o + 1] = n end end
  for _, n in ipairs(CGACTIONS) do if sp.acts[n] then add(CGGEN[n](S, (n == "file" or n == "directory" or n == "command") and word or prefix)) end end
  if sp.G then local dot = S.shopt.dotglob and "." or nil local g if X.needwalk(S, sp.G) then g = X.walkglob(S, sp.G, dot) else g = R.shellglob(S, sp.G, (dot or "") .. (X.ismb(S) and "" or "c")) end add(X.globpost(S, g, sp.G)) end
  if sp.W then add(cgprefix(cgwords(S, sp.W), prefix)) end
  if sp.F then say(S, "compgen: warning: -F option may not work as you expect")
    local f = S.funcs[sp.F] if f then
      local CV = {"COMP_LINE", "COMP_POINT", "COMP_CWORD", "COMP_KEY", "COMP_TYPE", "COMP_WORDS"}
      S.vars.COMP_LINE = {v = ""} S.vars.COMP_POINT = {v = "0"} S.vars.COMP_CWORD = {v = "-1"} S.vars.COMP_KEY = {v = "0"} S.vars.COMP_TYPE = {v = "0"}
      S.vars.COMP_WORDS = {a = {}}
      local ok, e = pcall(R.callfn, S, f, {sp.F, "compgen", word, ""})
      local fst = S.st
      for _, n in ipairs(CV) do S.vars[n] = nil end
      local r = S.vars.COMPREPLY S.vars.COMPREPLY = nil if not ok then error(e, 0) end
      if fst == 124 then r = nil end
      if r and r.a then for _, ix in ipairs(X.akeys(r.a)) do o[#o + 1] = r.a[ix] end elseif r and r.v then o[#o + 1] = r.v end end end
  if sp.C then say(S, "compgen: warning: -C option may not work as you expect")
    local nm = "__dsh_cgc" local ok, e = pcall(X.eval, S, nm .. "=$(COMP_LINE= COMP_POINT=0 " .. sp.C .. " compgen " .. X.quote(word) .. " '')", "compgen")
    local r = S.vars[nm] S.vars[nm] = nil if not ok then error(e, 0) end
    for l in ((r and r.v or "") .. "\n"):gmatch("([^\n]*)\n") do if l ~= "" then o[#o + 1] = l end end end
  if sp.X then local neg = sub(sp.X, 1, 1) == "!" and not (S.shopt.extglob and sub(sp.X, 1, 2) == "!(") local p = neg and sub(sp.X, 2) or sp.X
    p = gsub(p, "\\?&", function(m) return m == "&" and word or m end) -- (& is the word, \& an ampersand)
    local k = {} for _, n in ipairs(o) do local m = X.patmatch(S, p, n) and true or false if m == neg then k[#k + 1] = n end end o = k end
  if sp.P or sp.S then for x, n in ipairs(o) do o[x] = (sp.P or "") .. n .. (sp.S or "") end end
  if sp.opts.plusdirs then add(cgfiles(S, word, true)) end
  if #o == 0 and sp.opts.dirnames then add(cgfiles(S, word, true)) end
  if #o == 0 and sp.opts.default then add(cgfiles(S, word)) end
  if fl.V and S.vars[fl.V] and S.vars[fl.V].ro then X.rosay(S, fl.V) return 1 end
  if fl.V then local r = {a = {}} for x, n in ipairs(o) do r.a[x - 1] = n end S.vars[fl.V] = r
  else for _, n in ipairs(o) do out(n .. "\n") end end
  if not gen then return 0 end
  return #o > 0 and 0 or 1
end
-- enable: bash's builtins can be disabled (the name then finds a function or a file); none are loaded from files
local CGSPECIALB = {} for w in (". : break continue eval exec exit export readonly return set shift source times trap unset"):gmatch("%S+") do CGSPECIALB[w] = true end
local CGISB = {} for _, n in ipairs(CGBUILTINS) do CGISB[n] = true end
BB.enable = function(S, a)
  local fl, i = {}, 2
  while a[i] and match(a[i], "^%-.") do local x = a[i] if x == "--" then i = i + 1 break end
    local k = 2
    while k <= #x do local c = sub(x, k, k)
      if c == "f" then local v = sub(x, k + 1) if v == "" then i = i + 1 v = a[i] end
        if not v then say(S, "enable: -f: option requires an argument") return 2 end
        say(S, "enable: cannot open shared object " .. v .. ": loadable builtins are not supported") return 1
      elseif find("adnps", c, 1, true) then fl[c] = true k = k + 1
      else say(S, "enable: -" .. c .. ": invalid option") vp.write(2, "enable: usage: enable [-a] [-nps] [name ...]\n") return 2 end end
    i = i + 1 end
  S.bdisabled = S.bdisabled or {}
  local off = S.bdisabled
  if not a[i] or fl.p then
    for _, n in ipairs(CGBUILTINS) do
      if (not fl.s or CGSPECIALB[n]) and (fl.a or (fl.n and off[n]) or (not fl.n and not off[n])) then
        out("enable " .. (off[n] and "-n " or "") .. n .. "\n") end end
    return 0 end
  local st = 0
  for k = i, #a do local n = a[k]
    if fl.d then say(S, "enable: " .. n .. ": not dynamically loaded") st = 1
    elseif not CGISB[n] then say(S, "enable: " .. n .. ": not a shell builtin") st = 1
    elseif fl.n then off[n] = true else off[n] = nil end end
  return st
end
CGGEN.enabled = function(S, w) local off = S.bdisabled or {} local o = {} for _, n in ipairs(CGBUILTINS) do if not off[n] then o[#o + 1] = n end end return cgprefix(o, w) end
CGGEN.disabled = function(S, w) local off = S.bdisabled or {} local o = {} for _, n in ipairs(CGBUILTINS) do if off[n] then o[#o + 1] = n end end return cgprefix(o, w) end

-- hash: the commands found on PATH, with the times each ran, in bash's table order (256 buckets); emptied when
-- PATH is assigned. A name hashed with -p runs that file
local function htable(S) local t = S.hashed if not t then t = {A = {}, K = {}, Hnb = 256} S.hashed = t end return t end
function X.hashset(S, name, path) local t = htable(S) X.aput(t.A, name, {p = path, hits = 0, set = true}) X.akey(t, name) end
-- a hashed path as type and hash -t show it: one found by a relative PATH entry as ./DIR/NAME, hash -p's as given
function X.hshow(h) local p = h.p if not h.set and sub(p, 1, 1) ~= "/" and sub(p, 1, 2) ~= "./" then p = "./" .. p end return p end
function X.hashuse(S, name, path)
  if find(name, "/", 1, true) or not opton(S, "hashall") then return end
  local t = htable(S) local h = t.A[name]
  if h then h.hits = h.hits + 1 return end
  path = path or X.bwhich(S, name) if not path then return end
  if S.opts.posix and not vp.access(path, "x") then return end -- (posix: a file that would not run is not remembered)
  local w, dot, rel = R.which(S, name)
  X.aput(t.A, name, {p = path, hits = 1, chkdot = w == path and dot and sub(path, 1, 1) == "/" or nil, rel = w == path and rel or nil}) X.akey(t, name)
end
-- every executable file of that name on PATH, in PATH's order
function X.pathall(S, name)
  if find(name, "/", 1, true) then local p = X.bwhich(S, name) return p and {p} or {} end
  local o = {}
  for d in ((R.get(S, "PATH") or "") .. ":"):gmatch("([^:]*):") do d = R.tildepath(S, d)
    local p = d == "" and "./" .. name or sub(d, -1) == "/" and d .. name or d .. "/" .. name local st = vp.stat(p)
    if st and st.type ~= "d" and vp.access(p, "x") and not R.execignored(S, p) then o[#o + 1] = p end end
  return o
end
BB.hash = function(S, a)
  local fl, i, path = {}, 2, nil
  while a[i] and match(a[i], "^%-.") do local x = a[i] if x == "--" then i = i + 1 break end
    local k = 2
    while k <= #x do local c = sub(x, k, k)
      if c == "p" then local v = sub(x, k + 1) if v == "" then i = i + 1 v = a[i] end
        if not v then say(S, "hash: -p: option requires an argument") vp.write(2, "hash: usage: hash [-lr] [-p pathname] [-dt] [name ...]\n") return 2 end path = v k = #x + 1
      elseif find("dlrt", c, 1, true) then fl[c] = true k = k + 1
      else say(S, "hash: -" .. c .. ": invalid option") vp.write(2, "hash: usage: hash [-lr] [-p pathname] [-dt] [name ...]\n") return 2 end end
    i = i + 1 end
  if not opton(S, "hashall") then say(S, "hash: hashing disabled") return 1 end
  local t = htable(S)
  local names = {} for k = i, #a do names[#names + 1] = a[k] end
  if (fl.d or fl.t) and #names == 0 then say(S, "hash: -" .. (fl.d and "d" or "t") .. ": option requires an argument") return 1 end
  if fl.r then t.A, t.K, t.H = {}, {}, nil end
  if path and #names == 0 then vp.write(2, "hash: usage: hash [-lr] [-p pathname] [-dt] [name ...]\n") return 2 end
  if #names == 0 then
    if fl.r then return 0 end
    local ks = X.aorder(t)
    if #ks == 0 then if not fl.l and not S.opts.posix then out("hash: hash table empty\n") end return 0 end -- (posix mode: nothing)
    if not fl.l then out("hits\tcommand\n") end
    for _, n in ipairs(ks) do local h = t.A[n]
      if fl.l then out("builtin hash -p " .. X.xq(h.p) .. " " .. X.xq(n) .. "\n") else out(format("%4d\t%s\n", h.hits, h.p)) end end
    return 0 end
  local st = 0
  for _, n in ipairs(names) do
    if path then local ps = vp.stat(path)
      if ps and ps.type == "d" then say(S, "hash: " .. path .. ": Is a directory") st = 1 -- (any other path is taken as it is)
      elseif not find(n, "/", 1, true) then X.hashset(S, n, path) end
    elseif fl.d then if t.A[n] then X.aput(t.A, n, nil) X.adel(t, n) else say(S, "hash: " .. n .. ": not found") st = 1 end
    elseif fl.t then local h = t.A[n] if h then h.hits = h.hits + 1 end
      if h then h = X.checkdot(h, n) end
      if not h then say(S, "hash: " .. n .. ": not found") st = 1
      elseif fl.l then out("builtin hash -p " .. h.p .. " " .. n .. "\n") -- (as it is: bash quotes neither here)
      elseif #names > 1 then out(n .. "\t" .. X.hshow(h) .. "\n") else out(X.hshow(h) .. "\n") end
    elseif not find(n, "/", 1, true) and not S.funcs[n] and not ((BB[n] or B[n]) and not (S.bdisabled and S.bdisabled[n])) then
      local p = X.bwhich(S, n, true)
      -- (not found: what was hashed for it goes)
      if not p then say(S, "hash: " .. n .. ": not found") st = 1 if t.A[n] then X.aput(t.A, n, nil) X.adel(t, n) end
      else local w, dot, rel = R.which(S, n) X.aput(t.A, n, {p = p, hits = 0, chkdot = w == p and dot and sub(p, 1, 1) == "/" or nil, rel = w == p and rel or nil}) X.akey(t, n) end end end
  return st
end

local OPENEND = {["do"] = true, ["then"] = true, ["else"] = true, ["{"] = true, ["("] = true, ["|"] = true, ["&&"] = true,
  ["||"] = true, [";"] = true, ["&"] = true, ["in"] = true}
function X.histjoin(lines)
  local here = false
  for _, l in ipairs(lines) do if find(l, "<<", 1, true) then here = true end end
  local o = ""
  for k, l in ipairs(lines) do
    l = gsub(l, "\n$", "")
    if k == 1 then o = l
    elseif here then o = o .. "\n" .. l
    elseif match(o, "\\$") and #match(o, "\\*$") % 2 == 1 then o = sub(o, 1, -2) .. l
    elseif l == "" then
    else local w = match(o, "(%S+)%s*$") o = o .. ((not w or OPENEND[w] or match(w, "[|&;({]$")) and " " or "; ") .. l end
  end
  if here then return o .. "\n" end -- (bash keeps the newline that ends the here-document)
  return (gsub(o, "\\$", ""))
end
-- the history list: S.hist the entries, S.histt their times (seconds; false: none, which a script's entries have
-- while HISTTIMEFORMAT is not set); S.histline: the entry of the line being run. S.histbase: the entries HISTSIZE
-- dropped from the front (numbers go on from them, as bash's history_base); S.histnew: the entries this session added
-- that the file does not have yet (bash's history_lines_this_session, written at the end)
local function histdel(S, k) table.remove(S.hist, k) if S.histt then table.remove(S.histt, k) end if S.histline and S.histline >= k then S.histline = nil end
  local n = S.histnew or 0 if n > 0 and k > #S.hist + 1 - n then S.histnew = n - 1 end end
local function histclear(S) S.hist = {} S.histt = {} S.histline = nil S.histnew = 0 S.histbase = 0 end
-- HISTSIZE: at most that many entries (unset, empty, not a number or negative: no limit; 0: none)
function X.histlimit(S, name)
  local r = S.vars[name or "HISTSIZE"] local v = r and r.v ~= nil and match(tostring(r.v), "^%s*(%d+)%s*$")
  return v and tointeger(tonumber(v)) or nil end
function X.histtrim(S)
  local m = X.histlimit(S) local H = S.hist if not m or not H or #H <= m then return end
  local k = #H - m
  table.move(H, k + 1, #H, 1) for i = #H, m + 1, -1 do H[i] = nil end
  local T = S.histt if T then table.move(T, k + 1, k + m, 1) for i = #T, m + 1, -1 do T[i] = nil end end
  S.histbase = (S.histbase or 0) + k
  if S.histline then S.histline = S.histline > k and S.histline - k or nil end
end
function X.histpush(S, e, t)
  S.hist = S.hist or {} S.histt = S.histt or {}
  if t == nil then t = (S.inter or S.vars.HISTTIMEFORMAT and S.vars.HISTTIMEFORMAT.v ~= nil) and os.time() or false end
  local n = #S.hist + 1 S.hist[n] = e S.histt[n] = t
  local m = X.histlimit(S) if m and n > m then X.histtrim(S) n = #S.hist if m == 0 then return nil end end
  return n
end
-- A script must assign HISTTIMEFORMAT to enable multiline entries. An interactive shell also
-- uses an inherited setting. With a timestamp on the first line, each #<digits> starts an entry
-- that runs up to the next timestamp. Otherwise each nonempty command line stands alone.
local function histentries(S, h, emit)
  local stamp, lines
  local fmt = S.vars.HISTTIMEFORMAT
  local first = true
  while true do
    local l, err = h:read("l")
    if err then return nil end
    local ts = l and match(l, "^#(%d+)$")
    if ts or not l then
      if lines and #lines > 0 then emit(concat(lines, "\n"), stamp) end
      if not l then return true end
      if lines or first and fmt and fmt.v ~= nil and (S.inter or fmt.histassigned or fmt.tmp) then lines = {} end
      stamp = ts
    elseif lines then lines[#lines + 1] = l
    elseif l ~= "" then emit(l, stamp) stamp = nil end
    first = false
  end
end
-- a file's text read through the open hook, as the reader histentries wants: its lines, one read("l") at a time
local function histlines(S, f)
  local text = R.source(S, f) if not text then return nil end
  local pos = 1
  return {read = function() if pos > #text then return nil end
    local e = text:find("\n", pos, true) local l
    if e then l = text:sub(pos, e - 1) pos = e + 1 else l = text:sub(pos) pos = #text + 1 end
    return l end}
end
local function histread(S, h)
  local t0 = os.time()
  return histentries(S, h, function(e, ts) X.histpush(S, e, ts and tointeger(tonumber(ts)) or t0) end)
end
X.histread = histread
-- the history file's text for entries f..l (#<seconds> lines before them when HISTTIMEFORMAT is set, as bash)
local function histtext(S, f, l)
  local H, T, o = S.hist, S.histt or {}, {}
  local stamp = S.vars.HISTTIMEFORMAT and S.vars.HISTTIMEFORMAT.v ~= nil
  for k = f, l do if stamp and T[k] then o[#o + 1] = "#" .. tostring(T[k]) .. "\n" end o[#o + 1] = H[k] .. "\n" end
  return concat(o) end
-- the file a history file name stands for: a link is followed, so that the link stays (a dotfiles repository's)
local function histreal(f) local st = vp.stat(f) if not st then return f end local r = vp.realpath(f) return r or f end
-- a history file replaced whole: written beside it and renamed over it, so that a failure (a full disk, a signal)
-- leaves the old file as it was; the new one keeps its owner and mode. The user's bash shares the file
function X.histreplace(f, text)
  local dfs = require("dfs")
  -- Resolve links even when the final file still needs to be created.
  local ref, base, real = vp.openrec(f)
  if not ref or ref < 0 then return nil end
  -- the file replaced is asked about first as a write of its name, as sed -i does
  local st = not base and dfs.fstat(ref)
  vp.close(ref)
  if st and st.type == "p" then
    local fd = R.open(R.cur, f, "w")
    if not fd then return nil end
    local ok = vp.write(fd, text) ~= nil
    return vp.close(fd) and ok
  end
  if not base and (not st or st.type ~= "f") then return nil end
  f = real
  if not R.askreplace(R.cur, f) then return nil end
  local tmp = f .. ".dsh-" .. tostring(select(2, vp.self()) or os.time()) .. "-" .. tostring(math.random(1 << 30))
  local fd = R.open(R.cur, tmp, "p") if not fd then return nil end
  local ok = vp.write(fd, text) ~= nil and dfs.fsync(fd)
  local old = ok and R.open(R.cur, f, "r")
  if old then if not dfs.keepid(fd, old) then dfs.fchmod(fd, 384) end vp.close(old) end
  vp.close(fd)
  if not ok or not dfs.rename(tmp, f) then os.remove(tmp) return nil end
  return true end
-- entries appended to a history file (made 0600 when it is not there, bash)
function X.histappend(f, text)
  f = histreal(f)
  -- (a new file is made private, O_EXCL; one that is there is appended to)
  local fd if not vp.stat(f) then fd = R.open(R.cur, f, "p") end if not fd then fd = R.open(R.cur, f, "a") end if not fd then return nil end
  local ok = vp.write(fd, text) ~= nil vp.close(fd) return ok end
-- the file cut to its last n entries (a #<seconds> line goes with the entry after it), through X.histreplace
function X.histcut(S, f, n)
  local h = histlines(S, f) if not h then return true end
  local ents = {}
  local ok = histentries(S, h, function(e, ts) ents[#ents + 1] = (ts and "#" .. ts .. "\n" or "") .. e .. "\n" end)
  if not ok then return nil end
  if #ents <= n then return true end
  return X.histreplace(f, concat(ents, "", #ents - n + 1, #ents)) end
-- an interactive shell's history at its start (bash's load_history): HISTSIZE 500 and HISTFILESIZE as HISTSIZE when
-- not set, the file cut to HISTFILESIZE entries, then read
function X.histload(S)
  if not S.vars.HISTSIZE then S.vars.HISTSIZE = {v = "500"} end
  if not S.vars.HISTFILESIZE then local r = S.vars.HISTSIZE S.vars.HISTFILESIZE = {v = r and r.v or "500"} end
  local hf = R.get(S, "HISTFILE")
  -- (not when the start-up files made a list already: history -s in .bashrc)
  if not hf or hf == "" or #S.hist > 0 then return end
  local fm = X.histlimit(S, "HISTFILESIZE") if fm and vp.stat(hf) then X.histcut(S, hf, fm) end
  local f = histlines(S, hf) if f then histread(S, f) end
  X.histtrim(S) S.histnew = 0
end
-- at the end of an interactive shell (bash's maybe_save_shell_history): the entries this session added are appended
-- to HISTFILE, or the list written whole when HISTSIZE dropped some of them and histappend is off; then the file is
-- cut to HISTFILESIZE. Nothing is written when the session added nothing
function X.histsave(S)
  local n, H = S.histnew or 0, S.hist
  if n <= 0 or not H or not S.opts.history then return end
  local hf = R.get(S, "HISTFILE") if not hf or hf == "" then return end
  S.histnew = 0
  local ok
  if n <= #H or S.shopt.histappend then ok = X.histappend(hf, histtext(S, math.max(1, #H - n + 1), #H))
  else ok = X.histreplace(hf, histtext(S, 1, #H)) end
  if not ok then say(S, hf .. ": cannot write the history file") return end
  local fm = X.histlimit(S, "HISTFILESIZE") if fm and not X.histcut(S, hf, fm) then say(S, hf .. ": cannot write the history file") end
end
-- History expansion and word selection share the quoting rules. A command substitution
-- starts unquoted and restores the enclosing quote after its matching parenthesis.
local function histstep(s, i, c, stack)
  local q = stack.quote
  if c == "\\" and q ~= "'" then return i + 2 end
  if q == "'" or q == "$'" then
    if c == "'" then stack.quote = nil end
  elseif c == '"' then stack.quote = not q and '"'
  elseif not q and c == "'" then stack.quote = "'"
  elseif c == "$" and sub(s, i + 1, i + 1) == "(" then
    stack[#stack + 1] = q or false
    stack.quote = nil
    return i + 2, true
  elseif not q and c == "$" and sub(s, i + 1, i + 1) == "'" then
    stack.quote = "$'"
    return i + 2
  elseif not q and c == "(" and #stack > 0 then
    stack[#stack + 1] = "("
    return i + 1, true
  elseif not q and c == ")" and #stack > 0 then
    local outer = table.remove(stack)
    if outer == "(" then return i + 1, true end
    stack.quote = outer
  elseif not q and find(c, "[ \t\n;&|<>()]") then return i + 1, true end
  return i + 1
end
-- history expansion of a line read at the prompt (set -H, on in an interactive shell): !! !n !-n !str !?str?
-- with word designators (:n :^ :$ :* :n-m, or ! followed by ^ $ * directly) and the modifiers h t r e p q s/old/new/
-- g& &, and ^old^new at the start. Not in single quotes, not after a backslash, nor before a blank, = or (.
-- Returns the line (nil and the message when an event or a word is not there) and whether to only print it
local function histwords(s)
  local o, i, n = {}, 1, #s
  while i <= n do
    local c = sub(s, i, i)
    if find(c, "^%s") then i = i + 1
    elseif find(c, "^[;&|<>()]") then local m = match(s, "^[;&|<>]+", i) or c o[#o + 1] = m i = i + #m
    else local j, stack = i, {}
      while j <= n do local d = sub(s, j, j)
        if not stack.quote and #stack == 0 and find(d, "^[%s;&|<>()]") then break end
        j = histstep(s, j, d, stack)
      end
      o[#o + 1] = sub(s, i, j - 1) i = j end end
  return o end
-- Read a substitution field up to its delimiter or the end of the line. In the replacement an unescaped & is the match.
local function histfield(l, i, delim, old)
  local o = {}
  while i <= #l do
    local c = sub(l, i, i)
    if c == "\n" then break end
    if c == delim then i = i + 1 break end
    local d = sub(l, i + 1, i + 1)
    if c == "\\" and (d == delim or old and d == "&") then c = d i = i + 1
    elseif old and c == "&" then c = old end
    o[#o + 1] = c i = i + 1
  end
  return concat(o), i
end
local function histmods(S, t, l, i)
  local start, p = i, false
  while sub(l, i, i) == ":" do
    local m = sub(l, i + 1, i + 1)
    i = i + 2
    if m == "h" then t = match(t, "^(.*)/[^/]*$") or t
    elseif m == "t" then t = match(t, "([^/]*)$") or t
    elseif m == "r" then t = match(t, "^(.*)%.[^./]*$") or t
    elseif m == "e" then t = match(t, "(%.[^./]*)$") or ""
    elseif m == "p" then p = true
    elseif m == "q" then t = X.quote(t)
    else
      local g = m == "g" if g then m = sub(l, i, i) i = i + 1 end
      local old, new = S.histsearch, S.histrepl
      if m == "s" then
        local d = sub(l, i, i)
        if d == "" or d == "\n" then return nil, ":s: missing delimiter" end
        old, i = histfield(l, i + 1, d)
        if old == "" then old = S.histsearch end
        new, i = histfield(l, i, d, old)
      elseif m ~= "&" then return nil, (m == "\n" and "" or m) .. ": unrecognized history modifier" end
      if not old then return nil, sub(l, start, i - 1) .. ": no previous substitution" end
      S.histsearch, S.histrepl = old, new
      local a = find(t, old, 1, true)
      if not a then return nil, sub(l, start, i - 1) .. ": substitution failed" end
      -- Always advance in the original text, even when the replacement contains the search string.
      local o, k = {}, 1
      repeat
        o[#o + 1] = sub(t, k, a - 1) o[#o + 1] = new k = a + #old
        a = g and find(t, old, k, true)
      until not a
      o[#o + 1] = sub(t, k) t = concat(o)
    end
  end
  return t, p, i end
function X.histexp(S, l, context, stack)
  local H = S.hist or {}
  if not context and match(l, "^%^[^^]*%^") then l = "!!:s" .. l end
  local out, i, n, pr, changed = {}, 1, #l, false, false
  stack.quote = context
  local boundary = not context
  while i <= n do
    local c = sub(l, i, i)
    local quoted = stack.quote and stack.quote ~= '"'
    if c == "#" and not stack.quote and boundary and S.shopt.interactive_comments ~= false then out[#out + 1] = sub(l, i) break
    elseif not quoted and c == "$" and sub(l, i + 1, i + 2) == "{!" then out[#out + 1] = sub(l, i, i + 2) i = i + 3 boundary = false
    elseif not quoted and c == "!" and i < n and not find(sub(l, i + 1, i + 1), "^[%s=;&|<>()\"]") then
      local j, ev = i + 1, nil local spec
      local d = sub(l, j, j)
      if d == "!" then ev = H[#H] spec = "!!" j = j + 1
      elseif find(d, "^[%$%^%*:]") then ev = H[#H] spec = "!"
      elseif match(l, "^%-?%d", j) then local num = match(l, "^%-?%d+", j) j = j + #num local k = tonumber(num) ev = H[k < 0 and #H + 1 + k or k - (S.histbase or 0)] spec = "!" .. num
      elseif d == "?" then local e = find(l, "?", j + 1, true) local s = sub(l, j + 1, (e or n + 1) - 1) s = gsub(s, "\n$", "") j = (e or n) + 1
        for k = #H, 1, -1 do if find(H[k], s, 1, true) then ev = H[k] break end end spec = "!?" .. s
      else local s = match(l, "^[^%s:;&|<>()\"]+", j) j = j + #s
        for k = #H, 1, -1 do if sub(H[k], 1, #s) == s then ev = H[k] break end end spec = "!" .. s end
      if not ev then return nil, spec .. ": event not found" end
      local t = ev
      local wd = match(l, "^:?[%$%^%*]", j) or match(l, "^:%d+%-%d*", j) or match(l, "^:%d+%*?", j) or match(l, "^:%-%d+", j)
      if wd then j = j + #wd local w = histwords(ev) local x = gsub(wd, "^:", "")
        local function rng(a, b) if not w[a + 1] or (b and b + 1 > #w) then return nil end return concat(w, " ", a + 1, (b or #w - 1) + 1) end
        if x == "$" then t = w[#w] elseif x == "^" then t = w[2] elseif x == "*" then t = #w > 1 and concat(w, " ", 2) or ""
        elseif match(x, "^%d+$") then t = w[tonumber(x) + 1]
        elseif match(x, "^%d+%*$") then t = rng(tonumber(match(x, "%d+")))
        elseif match(x, "^%d+%-$") then t = rng(tonumber(match(x, "%d+")), #w - 2)
        elseif match(x, "^%d+%-%d+$") then local a, b = match(x, "^(%d+)%-(%d+)$") t = rng(tonumber(a), tonumber(b))
        elseif match(x, "^%-%d+$") then t = rng(0, tonumber(sub(x, 2))) end
        if not t then return nil, spec .. wd .. ": bad word specifier" end end
      if sub(l, j, j) == ":" then
        local p
        t, p, j = histmods(S, t, l, j)
        if not t then return nil, p end
        if p then pr = true end
      end
      out[#out + 1] = t changed = true i = j boundary = false
    else
      local start = i
      i, boundary = histstep(l, i, c, stack)
      out[#out + 1] = sub(l, start, i - 1)
    end
  end
  return concat(out), pr, changed end
function X.histadd(S)
  local b = X.ibuf X.ibuf = nil
  S.histline = nil -- (until this line is kept)
  if not b or not S.hist or not S.opts.history then return end
  local e = b.paste and X.histjoin({concat(b)}) or X.histjoin(b)
  if not find(e, "%S") then return end
  local hc = R.get(S, "HISTCONTROL") or ""
  local function has(w) return find(":" .. hc .. ":", ":" .. w .. ":", 1, true) or (w ~= "erasedups" and find(":" .. hc .. ":", ":ignoreboth:", 1, true)) end
  if has("ignorespace") and match(e, "^[ \t]") then return end
  if has("ignoredups") and S.hist[#S.hist] == e then return end
  -- HISTIGNORE: patterns a whole entry matches (& the previous entry)
  local hi = R.get(S, "HISTIGNORE")
  if hi and hi ~= "" then
    for _, p in ipairs(X.colonsplit(hi)) do
      if p == "&" then if S.hist[#S.hist] == e then return end
      elseif p ~= "" and X.match(S, e, p) then return end
    end
  end
  if has("erasedups") then for k = #S.hist, 1, -1 do if S.hist[k] == e then histdel(S, k) end end end
  S.histline = X.histpush(S, e) if S.histline then S.histnew = (S.histnew or 0) + 1 end
end
-- history and line editing belong to an interactive shell: a script sees bash's non-interactive answers. The list
-- is kept in memory; the file is HISTFILE: ~/.bash_history by default in an interactive shell (X.main), read at
-- the start and written at the end of an interactive shell (X.histload, X.histsave), or on request
local function histfile(S, f, who)
  f = f or R.get(S, "HISTFILE")
  if not f or f == "" then say(S, who .. ": HISTFILE: parameter null or not set") return nil end -- (none is assumed)
  return f
end
BB.history = function(S, a)
  -- (a script keeps a list too: what it reads under set -o history, and history -s)
  if not S.hist then S.hist = {} end
  if not S.histt then S.histt = {} end
  X.histtrim(S) -- (HISTSIZE made smaller since)
  local opts, i = X.getopt(S, a, 2, "cd:anrwps", "history [-c] [-d offset] [n] or history -a|-r|-w [filename] or history -s arg [arg...]")
  if not opts then return i end
  local has, del, file = {}, nil, nil
  for _, o in ipairs(opts) do has[o[1]] = true if o[1] == "d" then del = o[2] end
    if find("anrw", o[1], 1, true) then if file and file ~= o[1] then say(S, "history: cannot use more than one of -anrw") return 1 end file = o[1] end end
  -- the line being run: history -s and -p take its place (bash: when it was kept)
  local function dropline() if S.histline and S.histline == #S.hist then histdel(S, #S.hist) end S.histline = nil end
  local kept = S.histline and S.histline == #S.hist
  if has.c then histclear(S) end
  if has.s then
    if has.c and kept then return 0 end -- (bash: -s then takes away what it stored, as the line it replaces)
    dropline()
    if a[i] and X.histpush(S, concat(a, " ", i)) then S.histnew = (S.histnew or 0) + 1 end return 0
  end
  local H = S.hist
  if del then
    local x, y = match(del, "^(%-?%d+)%-(%-?%d+)$")
    if not x and not tointeger(tonumber(del)) then say(S, "history: " .. del .. ": invalid number") return 1 end
    local function pos(s) local n = tointeger(tonumber(s)) if not n then return nil end if n < 0 then n = #H + n + 1 else n = n - (S.histbase or 0) end return n end
    local f, l = pos(x or del), pos(y or del)
    if not f or not l or f < 1 or l > #H or f > l then say(S, "history: " .. del .. ": history position out of range") return 1 end
    for _ = f, l do histdel(S, f) end return 0
  end
  if has.p then
    dropline()
    say(S, "history: -p: history expansion is not supported by dialectsh") return 1
  end
  if file == "w" or file == "a" then
    -- -a takes the last histnew entries, including any imported by -r.
    local f = histfile(S, a[i], "history") if not f then return 1 end
    local n = S.histnew or 0
    if file == "a" and n <= 0 then return 0 end
    local ok if file == "w" then ok = X.histreplace(f, histtext(S, 1, #H)) else ok = X.histappend(f, histtext(S, math.max(1, #H - n + 1), #H)) end
    if not ok then say(S, "history: " .. f .. ": cannot create") return 1 end
    -- Exporting a copy leaves the pending entries for the normal exit save.
    local hf = R.get(S, "HISTFILE")
    if file == "a" or f == hf or hf and hf ~= "" and histreal(f) == histreal(hf) then S.histnew = 0 end
    return 0
  elseif file == "r" then
    local f = histfile(S, a[i], "history") if not f then return 1 end
    local h = histlines(S, f) if not h then return 1 end -- (bash: silently)
    local ok = histread(S, h) X.histtrim(S) return ok and 0 or 1
  elseif file == "n" then local f = histfile(S, a[i], "history") if not f then return 1 end
    say(S, "history: -n: reading new lines of the history file is not supported by dialectsh") return 1
  elseif has.c then return 0 end
  if a[i] and not tointeger(tonumber(a[i])) then say(S, "history: " .. a[i] .. ": numeric argument required") return 2 end
  if a[i + 1] then say(S, "history: too many arguments") -- (bash: the command is abandoned; under -c that ends the shell)
    if S.script then error({k = "exit", n = 1, err = true}, 0) end error({k = "abort", n = 2, soft = true}, 0) end
  local n = #H
  if a[i] then n = tointeger(tonumber(a[i])) if n < 0 then say(S, "history: " .. a[i] .. ": numeric argument required") return 1 end end
  -- HISTTIMEFORMAT: each entry's time by strftime (in the shell's TZ and LC_TIME) before it
  local tf = S.vars.HISTTIMEFORMAT and S.vars.HISTTIMEFORMAT.v
  local zone, loc
  if tf then
    local function lv(k) local r = S.vars[k] return r and r.v ~= nil and r.v ~= "" and tostring(r.v) or nil end
    local zr = S.vars.TZ local zv = zr and zr.x and zr.v ~= nil and tostring(zr.v) or nil
    if zv ~= os.getenv("TZ") then zone = zv or false end
    loc = lv("LC_ALL") or lv("LC_TIME") or lv("LANG")
  end
  for k = math.max(1, #H - n + 1), #H do
    local ts = tf and tf ~= "" and (S.histt[k] and vp.strftime(tostring(tf), S.histt[k], zone, loc) or "??") or ""
    out(string.format("%5d  %s%s\n", k + (S.histbase or 0), ts, H[k])) end
  return 0
end
-- fc: the entry named by a number (negative: back from this fc) or the latest that starts with a string
local function fcfind(S, s, cur)
  local H = S.hist
  local n = tointeger(tonumber(s))
  if n then if n < 0 then n = cur + n elseif n == 0 then n = cur - 1 else n = n - (S.histbase or 0) end
    if n < 1 then n = 1 end if n > cur then n = cur end return n end
  for k = cur - 1, 1, -1 do if sub(H[k], 1, #s) == s then return k end end
end
BB.fc = function(S, a)
  local H = S.hist or {}
  local i, ed, list, nonum, rev, re = 2, nil, false, false, false, false
  while a[i] and (match(a[i], "^%-%a") or a[i] == "--") do
    local x = a[i]
    if x == "-e" then ed = a[i + 1] i = i + 1
      if not ed then say(S, "fc: -e: option requires an argument") return 2 end
    elseif x == "--" then i = i + 1 break
    else for c in sub(x, 2):gmatch(".") do
        if c == "l" then list = true elseif c == "n" then nonum = true elseif c == "r" then rev = true elseif c == "s" then re = true
        else say(S, "fc: -" .. c .. ": invalid option") vp.write(2, "fc: usage: fc [-e ename] [-lnr] [first] [last] or fc -s [pat=rep] [command]\n") return 2 end end end
    i = i + 1
  end
  -- cur: this fc's place; a script's list (history -s) does not hold it: it would come next, and what fc runs
  -- takes the last entry's place (bash)
  local cur, at = #H, #H
  local held = S.histline and S.histline == #H -- (the line is kept: interactive, or set -o history in a script)
  if not held then cur = #H + 1 if #H == 0 then if re then say(S, "fc: no command found") return 1 end return 0 end end
  if re then
    local pat, rep
    if a[i] and find(a[i], "=", 1, true) then pat, rep = match(a[i], "^([^=]*)=(.*)$") i = i + 1 end
    local k = fcfind(S, a[i] or "-1", cur)
    if not k or k >= cur then say(S, "fc: no command found") return 1 end
    local c = H[k]
    if pat and pat ~= "" then local o, p = {}, 1
      while true do local s, e = find(c, pat, p, true) if not s then break end o[#o + 1] = sub(c, p, s - 1) .. rep p = e + 1 end
      c = concat(o) .. sub(c, p) end
    H[at] = c vp.write(2, c .. "\n")
    return X.eval(S, c, "fc")
  end
  if list then
    -- a number from the last entry on (or past it) is taken as not given (bash); a negative one counts back
    -- from this fc, clamped at the first; a text names the latest entry it starts
    local function lpos(s, dflt)
      local n = tointeger(tonumber(s))
      -- (bash keeps a number not negative in 32 bits: 4294967295 is -1; a negative one counts back as it is)
      if n and n >= 0 then n = ((n + 0x80000000) & 0xFFFFFFFF) - 0x80000000 if n > 0 then n = math.max(n - (S.histbase or 0), 1) end end
      if not n then local k = fcfind(S, s, cur) if not k or k >= cur then return nil end return k end
      if n < 0 then n = n < -cur and 1 or cur + n elseif n == 0 then n = cur - 1 elseif n >= cur - 1 then return dflt end
      return math.max(n, 1)
    end
    local f = math.max(1, cur - 16) if a[i] then f = lpos(a[i], f) end
    local l = cur - 1 if a[i + 1] then l = lpos(a[i + 1], l) end
    if not f or not l then say(S, "fc: no command found") return 1 end
    if l < 1 then l = 1 end
    local ks = {}
    if f <= l then for k = f, l do ks[#ks + 1] = k end else for k = f, l, -1 do ks[#ks + 1] = k end end
    if rev then local r = {} for k = #ks, 1, -1 do r[#r + 1] = ks[k] end ks = r end
    for _, k in ipairs(ks) do out((nonum and "" or tostring(k + (S.histbase or 0))) .. (S.opts.posix and "\t" or "\t ") .. H[k] .. "\n") end -- (posix mode: no blank)
    return 0
  end
  local f = fcfind(S, a[i] or "-1", cur)
  local l = a[i + 1] and fcfind(S, a[i + 1], cur) or f
  if not f or not l or f >= cur or l >= cur then say(S, "fc: history specification out of range") return 1 end
  local ks = {}
  if f <= l then for k = f, l do ks[#ks + 1] = H[k] end else for k = f, l, -1 do ks[#ks + 1] = H[k] end end
  ed = ed or R.get(S, "FCEDIT") or R.get(S, "EDITOR") or "vi"
  -- (the editor wants a name: a private new file made through the open hook, and removed through it)
  local dir = R.get(S, "TMPDIR") if not dir or dir == "" then dir = "/tmp" end
  local uniq = "/bash-fc." .. tostring(select(2, vp.self()) or os.time()) .. "." .. tostring(math.random(1 << 30))
  local tmp = dir:gsub("/+$", "") .. uniq
  local fd, why = R.open(S, tmp, "p")
  -- (an unusable TMPDIR falls back to /tmp, as bash does; a policy denial, why == true, does not)
  if not fd and why ~= true and dir ~= "/tmp" then tmp = "/tmp" .. uniq fd, why = R.open(S, tmp, "p") end
  if not fd then say(S, "fc: cannot create a temporary file") return 1 end
  local wok = vp.write(fd, concat(ks, "\n") .. "\n") vp.close(fd)
  if not wok then if R.askreplace(S, tmp) then os.remove(tmp) end say(S, "fc: cannot create a temporary file") return 1 end
  local r = X.eval(S, ed .. " " .. R.quote(tmp), "fc")
  local t = R.source(S, tmp) if R.askreplace(S, tmp) then os.remove(tmp) end
  if r ~= 0 or not t then if held then histdel(S, cur) end return r ~= 0 and r or 1 end
  H[at] = gsub(t, "\n$", "")
  vp.write(2, t)
  return X.eval(S, t, "fc")
end
BB.bind = function(S, a)
  -- interactive: taken and kept to no effect (no readline, no ~/.inputrc here); stock start-up files (fzf's key
  -- bindings) bind keys, and bash takes them without a word. A key that runs a command (-x) or types a text (a
  -- macro) is behaviour, not appearance: refused, so that a start-up file that counts on it is told
  if S.inter then
    local opt = true
    for k = 2, #a do local x = a[k]
      if opt and x == "--" then opt = false
      elseif opt and match(x, "^%-%a") then
        if find(x, "x", 2, true) then say(S, "bind: -x: keys that run a command are not supported by dialectsh (its line editor keeps its own keys)") return 1 end
        if match(x, "^%-[mfqurx]$") then opt = "arg" end
      elseif opt == "arg" then opt = true
      -- Treat each escape as one key character so an escaped quote cannot end the sequence.
      elseif match((gsub(x, "\\.", "_")), '^%s*"[^"]*"%s*:%s*["\']') or match(x, '^%s*[^%s:"]+%s*:%s*["\']') then
        say(S, "bind: " .. x .. ": key macros are not supported by dialectsh (its line editor keeps its own keys)") return 1 end
    end
    return 0
  end
  say(S, "bind: warning: line editing not enabled") return 0
end
BB.suspend = function(S, a)
  -- (-f, then no operand: one more is a usage error that abandons the line)
  local opts, i = X.getopt(S, a, 2, "f", "suspend (unsupported)")
  if not opts then return i end
  if a[i] then toomany(S, "suspend") end
  if S.inter then say(S, "suspend: cannot suspend: not supported by dialectsh") return 1 end
  say(S, "suspend: cannot suspend: no job control") return 1
end
-- cd: options -L -P -e (with -P: fail when the new directory's name cannot be had), one directory
BB.cd = function(S, a, who)
  who = who or "cd"
  local i, phys, e = 2, S.opts.physical or false, false -- (set -P: physical unless -L)
  while a[i] and match(a[i], "^%-.") and a[i] ~= "-" do
    if a[i] == "--" then i = i + 1 break end
    for c in sub(a[i], 2):gmatch(".") do
      if c == "L" then phys = false elseif c == "P" then phys = true elseif c == "e" then e = true
      else say(S, who .. ": -" .. c .. ": invalid option") vp.write(2, who .. ": usage: cd [-L|[-P [-e]]] [-@] [dir]\n") return 2 end
    end
    i = i + 1
  end
  if a[i + 1] then say(S, who .. ": too many arguments") return 2 end
  if a[i] == "" then say(S, who .. ": null directory") return 1 end
  S.cde = phys and e
  -- shopt cdable_vars: a name that is no directory here is a variable holding one (shown, as one found by CDPATH)
  local cv
  -- (only when CDPATH has none by that name either)
  local function incdpath(d) local cp = R.get(S, "CDPATH") if not cp then return false end
    for p in (cp .. ":"):gmatch("([^:]*):") do if p ~= "" and (vp.stat(p .. "/" .. d) or {}).type == "d" then return true end end return false end
  if S.shopt.cdable_vars and a[i] and isname(a[i]) and (vp.stat(a[i]) or {}).type ~= "d" and not incdpath(a[i]) then local v = R.get(S, a[i]) if v and v ~= "" and (vp.stat(v) or {}).type == "d" then a[i] = v cv = true end end
  local ok, r = pcall(B.cd, S, {"cd", phys and "-P" or "-L", "--", a[i]}, who)
  if ok and r == 0 and cv then out((R.get(S, "PWD") or "") .. "\n") end
  S.cde = nil
  if not ok then error(r, 0) end
  return r
end
BB.logout = function(S, a)
  if not S.loginsh then say(S, "logout: not login shell: use `exit'") return 1 end
  return BB.exit and BB.exit(S, {"exit", a[2]}) or B.exit(S, {"exit", a[2]})
end
-- help: the synopsis of each builtin and keyword (bash's interface); `help -s NAME` is what completion functions
-- read options from. A pattern matches the topics that start with it, or as a glob; none: status 1
local HELPSYN = [==[
!: ! PIPELINE
(( ... )): (( expression ))
.: . [-p path] filename [arguments]
:: :
[: [ arg... ]
[[ ... ]]: [[ expression ]]
alias: alias [-p] [name[=value] ... ]
bg: bg [job_spec ...]
bind: bind [arguments] (settings ignored)
break: break [n]
builtin: builtin [shell-builtin [arg ...]]
caller: caller [expr]
case: case WORD in [PATTERN [| PATTERN]...) COMMANDS ;;]... esac
cd: cd [-L|[-P [-e]]] [-@] [dir]
command: command [-pVv] command [arg ...]
compgen: compgen [-V varname] [-abcdefgjksuv] [-o option] [-A action] [-G globpat] [-W wordlist] [-F function] [-C command] [-X filterpat] [-P prefix] [-S suffix] [word]
complete: complete [-abcdefgjksuv] [-pr] [-DEI] [-o option] [-A action] [-G globpat] [-W wordlist] [-F function] [-C command] [-X filterpat] [-P prefix] [-S suffix] [name ...]
compopt: compopt [-o|+o option] [-DEI] [name ...]
continue: continue [n]
coproc: coproc [NAME] command [redirections]
declare: declare [-aAfFgiIlnrtux] [name[=value] ...] or declare -p [-aAfFilnrtux] [name ...]
dirs: dirs [-clpv] [+N] [-N]
disown: disown [-h] [-ar] [jobspec ... | pid ...]
echo: echo [-neE] [arg ...]
enable: enable [-a] [-nps] [name ...]
eval: eval [arg ...]
exec: exec [-cl] [-a name] [command [argument ...]] [redirection ...]
exit: exit [n]
export: export [-fn] [name[=value] ...] or export -p [-f]
false: false
fc: fc [-e ename] [-lnr] [first] [last] or fc -s [pat=rep] [command]
fg: fg [job_spec]
for: for NAME [in WORDS ... ] ; do COMMANDS; done
function: function name { COMMANDS ; } or name () { COMMANDS ; }
getopts: getopts optstring name [arg ...]
hash: hash [-lr] [-p pathname] [-dt] [name ...]
help: help [-dms] [pattern ...]
history: history [-c] [-d offset] [n] or history -a|-r|-w [filename] or history -s arg [arg...]
if: if COMMANDS; then COMMANDS; [ elif COMMANDS; then COMMANDS; ]... [ else COMMANDS; ] fi
jobs: jobs [-lnprs] [jobspec ...] or jobs -x command [args]
kill: kill [-s sigspec | -n signum | -sigspec] pid | jobspec ... or kill -l [sigspec]
let: let arg [arg ...]
local: local [option] name[=value] ...
logout: logout [n]
mapfile: mapfile [-d delim] [-n count] [-O origin] [-s count] [-t] [-u fd] [-C callback] [-c quantum] [array]
popd: popd [-n] [+N | -N]
printf: printf [-v var] format [arguments]
pushd: pushd [-n] [+N | -N | dir]
pwd: pwd [-LP]
read: read [-rs] [-a array] [-d delim] [-n nchars] [-N nchars] [-p prompt] [-t timeout] [-u fd] [name ...]
readarray: readarray [-d delim] [-n count] [-O origin] [-s count] [-t] [-u fd] [-C callback] [-c quantum] [array]
readonly: readonly [-aAf] [name[=value] ...] or readonly -p
return: return [n]
select: select NAME [in WORDS ... ;] do COMMANDS; done
set: set [-abefhkmnptuvxBCEHPT] [-o option-name] [--] [-] [arg ...]
shift: shift [n]
shopt: shopt [-pqsu] [-o] [optname ...]
source: source [-p path] filename [arguments]
suspend: suspend (unsupported)
test: test [expr]
time: time [-p] pipeline
times: times
trap: trap [-Plp] [[action] signal_spec ...]
true: true
type: type [-afptP] name [name ...]
typeset: typeset [-aAfFgiIlnrtux] name[=value] ... or typeset -p [-aAfFilnrtux] [name ...]
ulimit: ulimit [-SHabcdefiklmnpqrstuvxPRT] [limit]
umask: umask [-p] [-S] [mode]
unalias: unalias [-a] name [name ...]
unset: unset [-f] [-v] [-n] [name ...]
until: until COMMANDS; do COMMANDS-2; done
wait: wait [-fn] [-p var] [id ...]
while: while COMMANDS; do COMMANDS-2; done
{ ... }: { COMMANDS ; }
]==]
-- a line on what each one does, in dialectsh's words (bash's own texts are not reproduced)
local HELPDESC = [==[
!: Runs the pipeline and inverts its status.
(( ... )): Evaluates an arithmetic expression; status 0 when it is not zero.
.: Runs a file's commands in this shell.
:: Does nothing and succeeds.
[: The test command, ended by ].
[[ ... ]]: Tests a condition, with patterns and regular expressions, without word splitting.
alias: Defines or lists aliases.
bg: Continues stopped jobs in the background.
bind: Leaves key bindings unchanged. Interactive shells refuse -x and key macros.
break: Leaves the innermost loop, or the n-th one.
builtin: Runs a builtin, skipping functions of that name.
caller: Tells where the current function or sourced file was called from.
case: Runs the commands of the first pattern the word matches.
cd: Changes the working directory.
command: Runs a command, skipping functions; with -v or -V, tells what a name is.
compgen: Prints the completions of a word.
complete: Defines how a command's arguments are completed.
compopt: Changes completion options, also while completing.
continue: Goes on with the next turn of the innermost loop, or the n-th one.
coproc: Runs a command in the background with pipes to and from it.
declare: Sets variables and their attributes, or shows them.
dirs: Shows the directory stack.
disown: Removes jobs from the job table.
echo: Prints its arguments.
enable: Turns builtins on or off. Loadable builtins are not supported.
eval: Runs its arguments as shell code.
exec: Replaces the shell with a command, or changes this shell's redirections.
exit: Leaves the shell with a status.
export: Marks variables for the environment of commands.
false: Fails.
fc: Lists, edits or reruns commands from the history.
fg: Brings a job to the foreground.
for: Runs commands once for each word, or as an arithmetic loop.
function: Defines a function.
getopts: Reads the next option from the positional parameters.
hash: Remembers or forgets where commands are.
help: Shows the builtins and keywords.
history: Shows or changes the command history. Options -p and -n are not supported.
if: Runs commands depending on the status of others.
jobs: Lists the jobs.
kill: Sends a signal to processes or jobs; -l lists signals.
let: Evaluates arithmetic expressions.
local: Makes variables local to a function.
logout: Leaves a login shell.
mapfile: Reads lines into an array.
popd: Takes a directory off the stack and goes there.
printf: Prints its arguments by a format.
pushd: Puts a directory on the stack and goes there.
pwd: Prints the working directory.
read: Reads a line into variables. Line editing options -e, -E and -i are ignored.
readarray: Reads lines into an array (the same as mapfile).
readonly: Makes variables read-only, or lists them.
return: Leaves a function or sourced file with a status.
select: Shows a numbered menu of words and runs commands with the one picked.
set: Sets shell options and the positional parameters, or lists the variables.
shift: Drops the first n positional parameters.
shopt: Sets, clears or shows shell options.
source: Runs a file's commands in this shell.
suspend: Suspending this shell is not supported.
test: Checks files, strings and numbers; status 0 when true.
time: Runs a pipeline and reports how long it took.
times: Shows the CPU times of the shell and its children.
trap: Runs commands when the shell gets signals or reaches events.
true: Succeeds.
type: Tells how a name would run.
typeset: Sets variables and their attributes (the same as declare).
ulimit: Shows or sets resource limits.
umask: Shows or sets the file creation mask.
unalias: Removes aliases.
unset: Removes variables or functions.
until: Runs commands while a test fails.
wait: Waits for jobs or processes and returns their status.
while: Runs commands while a test succeeds.
{ ... }: Runs a list of commands as one group.
]==]
local HELPOPTS = {
  cd = {L = "Resolve the path using logical directory names.", P = "Resolve symbolic links in the path.", e = "Fail if the physical directory cannot be determined.", ["@"] = "Enter a directory of extended attributes where supported."},
  kill = {s = "Choose the signal by name.", n = "Choose the signal by number.", l = "List signal names or translate a signal number.", L = "List signals in a table."},
  read = {a = "Put the words into an indexed array.", d = "End the line at this character, not a newline.", e = "Ignored. Line editing is unavailable.", E = "Ignored. Line editing is unavailable.", i = "Accept initial text but ignore it.", n = "Stop after this many characters, or at the delimiter.", N = "Read exactly this many characters; the delimiter is not special.", p = "Show this prompt first, on a terminal.", r = "Keep backslashes as they are.", s = "Do not echo what is typed.", t = "Give up after this many seconds.", u = "Read from this file descriptor."},
  printf = {v = "Put the output into a variable, not on standard output."},
  help = {d = "Give each topic's one-line description.", m = "Show each topic as a manual page.", s = "Give each topic's synopsis only."},
}
local function helpopts(t)
  local h, text = HELPOPTS[t[1]], {}
  if h then for _, c in ipairs(sortedkeys(h)) do text[#text + 1] = "    -" .. c .. "  " .. h[c] .. "\n" end end
  return concat(text)
end
local helptopics
BB.help = function(S, a)
  if not helptopics then helptopics = {} local d = {}
    for l in string.gmatch(HELPDESC, "[^\n]+") do local t, s = match(l, "^(.-): (.*)$") d[t] = s end
    for l in string.gmatch(HELPSYN, "[^\n]+") do local t, s = match(l, "^(.-): (.*)$") helptopics[#helptopics + 1] = {t, s, d[t] or ""} end end
  local i, o = 2, {}
  while a[i] and match(a[i], "^%-.") and a[i] ~= "--" do
    for c in string.gmatch(sub(a[i], 2), ".") do if not find("dms", c, 1, true) then say(S, "help: -" .. c .. ": invalid option") vp.write(2, "help: usage: help [-dms] [pattern ...]\n") return 2 end o[c] = true end i = i + 1 end
  if a[i] == "--" then i = i + 1 end
  if not a[i] then out("dialectsh bash dialect: the builtin commands and keywords. `help NAME' shows one; `help -d PATTERN' says in a\nline what each one that matches does.\n\n") for _, t in ipairs(helptopics) do out(t[2] .. "\n") end return 0 end
  local any = false
  local function isglob(p) return find(p, "[*?]") or find(p, "%[.-%]") end
  -- (a first pattern with glob characters: one heading naming all the patterns, before what they match, bash)
  local hd = isglob(a[i]) and "Shell commands matching keyword" .. (#a > i and "s" or "") .. " `" .. concat(a, ", ", i) .. "'\n\n"
  for k = i, #a do local p = a[k] local hits = {}
    local glob = isglob(p)
    -- (a topic of exactly that name is the one shown; else those it begins or, as a pattern, matches, bash)
    for _, t in ipairs(helptopics) do if t[1] == p then hits[1] = t end end
    if #hits == 0 then for _, t in ipairs(helptopics) do if sub(t[1], 1, #p) == p or (glob and X.match(S, t[1], p)) then hits[#hits + 1] = t end end end
    if hd and #hits > 0 then out(hd) hd = nil end
    for _, t in ipairs(hits) do any = true
      if o.d then out(t[1] .. " - " .. t[3] .. "\n") elseif o.s then out(t[1] .. ": " .. t[2] .. "\n")
      elseif o.m then out("NAME\n    " .. t[1] .. " - " .. t[3] .. "\n\nSYNOPSIS\n    " .. t[2] .. "\n\n")
      else out(t[1] .. ": " .. t[2] .. "\n    " .. t[3] .. "\n" .. helpopts(t) .. "    (the bash manual has the details)\n\n") end end end
  if not any then local p = a[#a] say(S, "help: no topic matches `" .. p .. "'; `help' lists them all") return 1 end
  return 0
end

-- test and [ (the POSIX argument-count rules, bash operators) ------------------------------------------
local UNARY = {}
for o in ("-a -b -c -d -e -f -g -h -k -p -r -s -t -u -w -x -G -L -N -O -S -z -n -o -v -R"):gmatch("%S+") do UNARY[o] = true end
local BIN = {}
for o in ("= == != < > -eq -ne -lt -le -gt -ge -ef -nt -ot"):gmatch("%S+") do BIN[o] = true end
local function tnum(S, name, s)
  local v = match(s, "^%s*([-+]?%d+)%s*$")
  -- (a number past 64 bits is read as a float: no integer either)
  local n = v and tonumber(v) if n and math.type(n) ~= "integer" then n = nil end
  if not n then error({k = "test", m = name .. ": " .. s .. ": integer expected"}, 0) end
  return n
end
local function tbin(S, name, op, x, y)
  if op == "=" or op == "==" then return x == y elseif op == "!=" then return x ~= y
  elseif op == "<" then if S.opts.posix then return X.collate(S, x, y) < 0 end return x < y
  elseif op == ">" then if S.opts.posix then return X.collate(S, x, y) > 0 end return x > y end
  if op == "-eq" or op == "-ne" or op == "-lt" or op == "-le" or op == "-gt" or op == "-ge" then
    local a, b = tnum(S, name, x), tnum(S, name, y)
    if op == "-eq" then return a == b elseif op == "-ne" then return a ~= b elseif op == "-lt" then return a < b
    elseif op == "-le" then return a <= b elseif op == "-gt" then return a > b else return a >= b end
  end
  return X.test2(S, op, x, y)
end
local function tun(S, op, x, name)
  local ok, r = pcall(X.test1, S, op, x, true) -- (test: a -v operand's subscript is expanded once; not in [[ ]])
  if not ok then if type(r) == "table" and r.k == "cond2" then error({k = "test", m = (r.cmd and r.m) and (name .. ": " .. r.m) or r.m}, 0) end error(r, 0) end
  return r
end
local TEST
local function texpr(S, name, t)
  local p = 1
  local orx
  local function prim()
    local x = t[p]
    if x == nil then error({k = "test", m = name .. ": argument expected"}, 0) end
    if x == "!" then p = p + 1 return not prim() end
    if x == "(" then
      p = p + 1
      do local j = p while t[j] and t[j] ~= ")" do j = j + 1 end
        if t[j] and j - p >= 1 and j - p <= 3 then local r = TEST(S, name, table.move(t, p, j - 1, 1, {})) p = j + 1 return r end end
      local r = orx()
      if t[p] ~= ")" then error({k = "test", m = name .. ": `)' expected" .. (t[p] and ", found " .. t[p] or "")}, 0) end
      p = p + 1 return r
    end
    if t[p + 1] and BIN[t[p + 1]] and t[p + 2] ~= nil then local r = tbin(S, name, t[p + 1], x, t[p + 2]) p = p + 3 return r end
    if UNARY[x] and t[p + 1] ~= nil then p = p + 2 return tun(S, x, t[p - 1], name) end
    p = p + 1 return x ~= ""
  end
  local function andx() local r = prim() while t[p] == "-a" do p = p + 1 local r2 = prim() r = r and r2 end return r end
  function orx() local r = andx() while t[p] == "-o" do p = p + 1 local r2 = andx() r = r or r2 end return r end
  local r = orx()
  if t[p] ~= nil then error({k = "test", m = name .. (UNARY[t[p]] and ": syntax error: `" .. t[p] .. "' unexpected" or ": too many arguments")}, 0) end
  return r
end
local function test(S, name, t)
  TEST = test
  local n = #t
  local function go()
    if n == 0 then return false end
    if n == 1 then return t[1] ~= "" end
    if n == 2 then
      if t[1] == "!" then return t[2] == "" end
      if UNARY[t[1]] then return tun(S, t[1], t[2], name) end
      error({k = "test", m = name .. ": " .. t[1] .. ": unary operator expected"}, 0)
    end
    if n == 3 then
      if BIN[t[2]] then return tbin(S, name, t[2], t[1], t[3]) end
      if t[2] == "-a" then return t[1] ~= "" and t[3] ~= "" end
      if t[2] == "-o" then return t[1] ~= "" or t[3] ~= "" end
      if t[1] == "!" then local u = {t[2], t[3]} return not test(S, name, u) end
      if t[1] == "(" and t[3] == ")" then return t[2] ~= "" end
      error({k = "test", m = name .. ": " .. t[2] .. ": binary operator expected"}, 0)
    end
    if n == 4 then
      if t[1] == "!" then return not test(S, name, {t[2], t[3], t[4]}) end
      if t[1] == "(" and t[4] == ")" then return test(S, name, {t[2], t[3]}) end
    end
    return texpr(S, name, t)
  end
  return go()
end
BB.test = function(S, a)
  local t = table.move(a, 2, #a, 1, {})
  local ok, r = pcall(test, S, "test", t)
  if not ok then if type(r) == "table" and r.k == "test" then if r.m then say(S, r.m) end return 2 end error(r, 0) end
  return r and 0 or 1
end
BB["["] = function(S, a)
  if a[#a] ~= "]" then say(S, "[: missing `]'") return 2 end
  local t = table.move(a, 2, #a - 1, 1, {})
  local ok, r = pcall(test, S, "[", t)
  if not ok then if type(r) == "table" and r.k == "test" then if r.m then say(S, r.m) end return 2 end error(r, 0) end
  return r and 0 or 1
end

-- directories ------------------------------------------------------------------------------------
-- the stack as bash numbers it: 0 the working directory, then the pushed ones, newest first
-- (no working directory to be had, a removed one forgotten: dirs tells it and shows bash's stand-in)
local NOCWD = ": error retrieving current directory: getcwd: cannot access parent directories: No such file or directory\n"
local function dstack(S, who) local c = S.cwd or vp.getcwd()
  if not c then if who then vp.write(2, who .. NOCWD) end c = "<no current directory>" end
  local o = {c} local d = S.dirstack or {} for k = #d, 1, -1 do o[#o + 1] = d[k] end return o end
local function dset(S, l) local d = {} for k = #l, 2, -1 do d[#d + 1] = l[k] end S.dirstack = d end
local function dtilde(S, p, long)
  local h = scalar(S, "HOME")
  if long or not h or h == "" or h == "/" then return p end
  if p == h then return "~" end
  if sub(p, 1, #h + 1) == h .. "/" then return "~" .. sub(p, #h + 1) end
  return p
end
local function dshow(S, l, long, lines, num)
  if num then for k, p in ipairs(l) do out(format("%2d  %s\n", k - 1, dtilde(S, p, long))) end return end
  local o = {} for k, p in ipairs(l) do o[k] = dtilde(S, p, long) end
  out(concat(o, lines and "\n" or " ") .. "\n")
end
-- +N counts from the left (0 the working directory), -N from the right; nil when outside the stack
local function dindex(l, x) local sgn, n = match(x, "^([+-])(%d+)$") n = n and tointeger(tonumber(n))
  if not n then return nil end
  local k = sgn == "+" and n + 1 or #l - n
  if k < 1 or k > #l then return nil, n end
  return k
end
BB.dirs = function(S, a)
  local fl, pick = {}, nil
  for k = 2, #a do local x = a[k]
    if x == "--" then break end -- (what follows is not looked at, bash)
    if match(x, "^[+-]%d+$") and tointeger(tonumber(sub(x, 2))) then pick = x
    elseif match(x, "^%-[clpv]$") then fl[sub(x, 2)] = true
    elseif match(x, "^[+-]") then say(S, "dirs: " .. x .. ": invalid number") vp.write(2, "dirs: usage: dirs [-clpv] [+N] [-N]\n") return 2
    else say(S, "dirs: " .. x .. ": invalid option") vp.write(2, "dirs: usage: dirs [-clpv] [+N] [-N]\n") return 2 end end
  if fl.c then S.dirstack = {} return 0 end
  local l = dstack(S, "dirs")
  if pick then local k, n = dindex(l, pick)
    if not k then say(S, "dirs: " .. (#l == 1 and "directory stack empty" or n .. ": directory stack index out of range")) return 1 end
    if fl.v then out(format("%2d  %s\n", k - 1, dtilde(S, l[k], fl.l))) else out(dtilde(S, l[k], fl.l) .. "\n") end
    return 0 end
  dshow(S, l, fl.l, fl.p, fl.v)
  return 0
end
-- pwd: -L the directory the shell keeps (as cd made it), -P the physical one; the last of them counts (set -o
-- physical: -P); getcwd failing (a removed directory) is told, status 1
BB.pwd = function(S, a)
  local opts, i = X.getopt(S, a, 2, "LP", "pwd [-LP]")
  if not opts then return i end
  local phys = S.opts.physical or false
  for _, o in ipairs(opts) do phys = o[1] == "P" end
  local d = not phys and S.cwd
  if not d then d = vp.getcwd()
    -- (bash: told without a line number; the directory it kept is forgotten)
    if not d then vp.write(2, "pwd: error retrieving current directory: getcwd: cannot access parent directories: No such file or directory\n") S.cwd = nil return 1 end end
  if phys and S.opts.posix then S.cwd = d pcall(R.set, S, "PWD", d) end -- (posix mode: -P sets PWD to what it found)
  out(d .. "\n") return 0
end
-- pushd/popd arguments: -n anywhere, the first operand taken (-- before one), a - word that is no +N/-N refused
local DUSE = {pushd = "pushd [-n] [+N | -N | dir]", popd = "popd [-n] [+N | -N]"}
local function dargs(S, a, name)
  local nocd, x, k = false, nil, 2
  local xk, nb, lit -- (where x is, and whether -n came before it; lit: after --, pushd's +N is a directory)
  while a[k] do local w = a[k]
    if w == "-n" then nocd = true
    elseif w == "--" then if x == nil then x = a[k + 1] xk, nb = k + 1, nocd lit = true end k = k + 1
    elseif x == nil then
      if match(w, "^%-") and not match(w, "^%-%d+$") and not (name == "pushd" and w == "-") then
        say(S, name .. ": " .. w .. ": invalid number") vp.write(2, name .. ": usage: " .. DUSE[name] .. "\n") return nil, 2 end
      x = w xk, nb = k, nocd
    -- (of several: popd's last is the one, each told when it is no index; pushd's last index after an index)
    elseif not lit and match(x, "^[+-]%d+$") and (name == "popd" or match(w, "^[+-]%d+$")) then
      if name == "popd" and not match(w, "^[+-]%d+$") then say(S, "popd: " .. w .. ": invalid argument") vp.write(2, "popd: usage: " .. DUSE[name] .. "\n") return nil, 2 end
      x = w xk, nb = k, nocd end
    k = k + 1 end
  -- (pushd DIR with any word after it, no -n before it: too many arguments)
  if name == "pushd" and x and xk and not nb and a[xk + 1] ~= nil and not match(x, "^[+-]%d+$") then say(S, "pushd: too many arguments") return nil, 1 end
  return nocd, x, lit
end
-- (the stack shown: a write error is told, the command still succeeds; zsh shows it only when interactive)
local function dshow0(S, name) if S.zsh and not S.inter then return 0 end dshow(S, dstack(S)) if S.wfail then local w = S.wfail S.wfail = nil X.wfail(S, name, w[1], w[2]) end return 0 end
BB.pushd = function(S, a)
  local nocd, x, lit = dargs(S, a, "pushd")
  if nocd == nil then return x end
  if not (S.cwd or vp.getcwd()) then vp.write(2, "pushd" .. NOCWD) return 1 end
  local l = dstack(S)
  if not x then
    -- (-n alone: nothing to do, even with no other directory, bash)
    if nocd then return 0 end
    if #l < 2 then say(S, "pushd: no other directory") return 1 end
    l[1], l[2] = l[2], l[1]
    local r = BB.cd(S, {"cd", "--", l[1]}, "pushd") if r ~= 0 then return r end
    l[1] = S.cwd or vp.getcwd() dset(S, l)
  elseif not lit and match(x, "^[+-]%d+$") then
    local k = dindex(l, x)
    if #l == 1 and k ~= 1 then say(S, "pushd: directory stack empty") return 1 end -- (+0 and -0 there: the stack as it is)
    if not k then say(S, "pushd: " .. x .. ": directory stack index out of range") return 1 end
    local o = {} for m = k, #l do o[#o + 1] = l[m] end for m = 1, k - 1 do o[#o + 1] = l[m] end
    if not nocd then local r = BB.cd(S, {"cd", "--", o[1]}, "pushd") if r ~= 0 then return r end o[1] = S.cwd or vp.getcwd() end
    dset(S, o) if nocd then return 0 end -- (-n +N: the stack not shown)
  elseif x == "" and not nocd then say(S, "pushd: null directory") return 1
  else
    if nocd then table.insert(l, 2, x) dset(S, l)
    else local r = BB.cd(S, {"cd", "--", x}, "pushd") if r ~= 0 then return r end
      table.insert(l, 1, S.cwd or vp.getcwd()) dset(S, l) end
  end
  return dshow0(S, "pushd")
end
BB.popd = function(S, a)
  -- (what follows -- is not looked at: a plain popd, bash)
  local nocd, x, lit = dargs(S, a, "popd") if lit then x = nil end
  if nocd == nil then return x end
  local l = dstack(S)
  if x == "" then x = "-0" end -- (an empty argument: as -0, bash)
  -- (an operand that is no index is told before an empty stack is)
  if x and not match(x, "^[+-]%d+$") then say(S, "popd: " .. x .. ": invalid argument") vp.write(2, "popd: usage: popd [-n] [+N | -N]\n") return 2 end
  if #l == 1 then say(S, "popd: directory stack empty") return 1 end
  local k = 1
  if x then
    if not match(x, "^[+-]%d+$") then say(S, "popd: " .. x .. ": invalid argument") vp.write(2, "popd: usage: popd [-n] [+N | -N]\n") return 2 end
    k = dindex(l, x) if not k then say(S, "popd: " .. x .. ": directory stack index out of range") return 1 end
  elseif nocd then k = 2 end
  table.remove(l, k)
  if k == 1 and not nocd then local r = BB.cd(S, {"cd", "--", l[1]}, "popd") if r ~= 0 then return r end l[1] = S.cwd or vp.getcwd() end
  dset(S, l)
  return dshow0(S, "popd")
end
BB.wait = function(S, a) return B.wait(S, a) end
-- umask: -p prints a command that restores the mask, -S symbolically
-- a mode for umask: octal (at most 07777), or symbolic clauses [ugoa]*([-+=][rwxXstugo]*)+ joined by commas; the
-- permissions u, g and o copy that class as it was before the whole mode; no class letter means all three
local function umaskmode(S, m)
  if match(m, "^%d") then
    if not match(m, "^[0-7]+$") or #gsub(m, "^0+", "") > 4 or tonumber(m, 8) > 4095 then say(S, "umask: " .. m .. ": octal number out of range") return nil end
    return tonumber(m, 8) & 511
  end
  local orig = (~vp.umask()) & 511 -- the permissions the mask leaves
  local perm = orig
  local i = 1
  local function c() return sub(m, i, i) end
  local function bad(what) local ch = i <= #m and c() or "\0" say(S, "umask: `" .. ch .. "': invalid symbolic mode " .. what) return nil end
  while true do
    local who = 0
    while match(c(), "^[ugoa]$") do local w = c() who = who | (w == "u" and 448 or w == "g" and 56 or w == "o" and 7 or 511) i = i + 1 end
    if who == 0 then who = 511 end
    if not match(c(), "^[-+=]$") then return bad("operator") end
    while match(c(), "^[-+=]$") do
      local op = c() i = i + 1
      local v = 0
      while i <= #m and c() ~= "," and not match(c(), "^[-+=]$") do
        local p = c()
        if p == "r" then v = v | 4 elseif p == "w" then v = v | 2 elseif p == "x" then v = v | 1
        elseif p == "X" then if orig & 73 ~= 0 then v = v | 1 end
        elseif p == "s" or p == "t" then
        elseif p == "u" then v = (orig >> 6) & 7 elseif p == "g" then v = (orig >> 3) & 7 elseif p == "o" then v = orig & 7
        else return bad("character") end
        i = i + 1
      end
      local bits = (v << 6 | v << 3 | v) & who
      if op == "=" then perm = (perm & ~who) | bits elseif op == "+" then perm = perm | bits else perm = perm & ~bits end
    end
    if i > #m then break end
    if c() ~= "," then return bad("operator") end
    i = i + 1
  end
  return (~perm) & 511
end
BB.umask = function(S, a)
  local i, p, sym = 2, false, false
  while a[i] and match(a[i], "^%-.") and a[i] ~= "--" do
    for ch in sub(a[i], 2):gmatch(".") do
      if ch == "p" then p = true elseif ch == "S" then sym = true
      else say(S, "umask: -" .. ch .. ": invalid option") vp.write(2, "umask: usage: umask [-p] [-S] [mode]\n") return 2 end
    end
    i = i + 1
  end
  if a[i] == "--" then i = i + 1 end
  local setting = a[i] ~= nil
  if a[i] then local n = umaskmode(S, a[i]) if not n then return 1 end vp.umask(n)
    if not sym then return 0 end end
  if setting then p = false end
  if sym then local m = vp.umask() local function q(n) local x = 7 & ~(m >> n) return ((x & 4) > 0 and "r" or "") .. ((x & 2) > 0 and "w" or "") .. ((x & 1) > 0 and "x" or "") end
    out((p and "umask -S " or "") .. "u=" .. q(6) .. ",g=" .. q(3) .. ",o=" .. q(0) .. "\n")
  else out((p and "umask " or "") .. format("%04o", vp.umask()) .. "\n") end
  return 0
end

-- startup --------------------------------------------------------------------------------------------
-- a compound value given as text (declare -a x='(1 2)'): parsed with the frontend
function X.compoundfn(S, value)
  local fe = R.frontend("bash")
  local code = fe.compound and fe.compound(value)
  if not code then return nil end
  local f = load(code, "=compound", "t", R.genv)
  return f and f()
end
-- bash [options] [file [args]] | bash -c string [name [args]]
local KNOWNLONG = {["--debug"] = 1, ["--debugger"] = 1, ["--dump-po-strings"] = 1, ["--dump-strings"] = 1,
  ["--pretty-print"] = 1, ["-D"] = 1}
-- --help: bash's usage, with what this bash leaves out
local BASHUSAGE = [[
Usage:	bash [long option] [option] ...
	bash [long option] [option] script-file ...
Long options:
	--dump TEXT  (print the Lua that TEXT compiles to)
	--init-file FILE
	--login
	--noediting
	--noprofile
	--norc
	--posix
	--rcfile FILE
	--verbose
	--version
	--help
Shell options:
	-ils or -c command or -O shopt_option		(invocation only)
	-abefhkmnptuvxBCEHPT or -o option
Not supported: restricted mode (-r, --restricted), --debug, --debugger, --dump-strings,
--dump-po-strings, --pretty-print and -D.
More help: bash -c "help set" lists the shell options, bash -c help the builtin commands.
docs/frontends/bash.md in the dialectsh source says what differs from GNU bash.
]]
-- (S given with -e on: status 1, no usage, bash)
function X.badopt(o, S)
  if KNOWNLONG[o] then vp.write(2, (X.shname or "bash") .. ": " .. o .. ": not supported by dialectsh\n") return 2 end
  if S and S.opts.errexit then vp.write(2, (X.shname or "bash") .. ": " .. o .. ": invalid option\n") return 1 end
  vp.write(2, (X.shname or "bash") .. ": " .. o .. ": invalid option\nUsage: bash [long option] [option] ... [-c command [name [arg ...]] | script [arg ...]]\n")
  return 2
end
-- the long options bash takes, with - or --, before any short one
local LONGOPT = {norc = 1, noprofile = 1, noediting = 1, login = 1, posix = 1, verbose = 1, rcfile = 1, ["init-file"] = 1,
  version = 1, restricted = 1, dump = 1, debug = 1, debugger = 1, ["dump-po-strings"] = 1, ["dump-strings"] = 1, help = 1, ["pretty-print"] = 1}
function X.args(S, argv)
  X.init(S)
  -- $BASH: the path this shell was started by
  local a0 = argv[0] or "bash"
  X.shname = a0 -- (as invoked: what the shell's own startup messages are told under)
  if S.lastarg == nil then S.lastarg = a0 end -- ($_ with none inherited: the name the shell was started by)
  -- a login shell: argv[0] starting with `-` (login(1), exec -l), or -l / --login
  if sub(a0, 1, 1) == "-" then S.loginsh = true a0 = sub(a0, 2) if a0 == "" then a0 = "bash" end end
  if not find(a0, "/", 1, true) then a0 = R.which(S, a0) or a0 end
  if sub(a0, 1, 1) ~= "/" then a0 = (S.cwd or vp.getcwd()) .. "/" .. a0 end
  S.vars.BASH = {v = a0}
  local i, dashc, stdin = 1, false, false
  local short, shopts = false, {} -- (a short option seen: no long one after it; -O and +O, applied after the others, bash)
  while argv[i] do
    local x = argv[i]
    if x == "--" or x == "-" then i = i + 1 break end
    if x == "+" then i = i + 1 goto nextopt end -- (a lone + is passed over, bash)
    do local ln = not short and (match(x, "^%-%-(.+)$") or match(x, "^%-(%a[%w-]+)$"))
      if ln and LONGOPT[ln] then x = "--" .. ln elseif ln and sub(x, 2, 2) == "-" then return X.badopt(x, S) end end
    if short and match(x, "^%-%-.") then return X.badopt("--", S) end -- (after a short option: - is no option letter, bash)
    -- restricted mode is not there: refused, not run as an ordinary shell (+r: off, as it is)
    if x == "--restricted" or match(x, "^%-[^-]") and find(x, "r", 2, true) then
      vp.write(2, "bash: restricted mode (-r) is not supported by dialectsh\n") return 2 end
    if x == "--norc" or x == "--noprofile" or x == "--noediting" or x == "--login" or x == "--posix" then
      if x == "--posix" then setopt(S, "posix", true) elseif x == "--login" then S.loginsh = true elseif x == "--noprofile" then S.noprofile = true
      elseif x == "--norc" then S.norc = true elseif x == "--noediting" then S.noediting = true end
      i = i + 1
    elseif x == "--version" then out(R.version("bash") .. "\n") return 0
    elseif x == "--help" then out(R.version("bash") .. "\n" .. BASHUSAGE) return 0
    elseif (x == "--rcfile" or x == "--init-file" or x == "--dump") and argv[i + 1] == nil then
      vp.write(2, (X.shname or "bash") .. ": " .. sub(x, 3) .. ": option requires an argument\n") return 2
    elseif x == "--rcfile" or x == "--init-file" then
      S.rcfile = argv[i + 1] i = i + 2
    elseif x == "--dump" then
      local ok, c = pcall(R.compile, "bash", argv[i + 1], S)
      if not ok then if type(c) == "table" and c.k == "syntax" then vp.write(2, (X.shname or "bash") .. ": " .. tostring(c.m) .. "\n") return 2 end error(c, 0) end
      R.out(c .. "\n") return 0
    elseif match(x, "^[-+].") and not match(x, "^%-%-.") or short and match(x, "^%-%-.") then
      local on = sub(x, 1, 1) == "-" short = true
      for c in sub(x, 2):gmatch(".") do
        if c == "c" then dashc = true
        -- (an unknown option name is refused, the shell does not start; none: the options listed, as set -o / +o)
        elseif c == "o" then local n = argv[i + 1] i = i + 1
          if n == nil then pcall(BB.set, S, {"set", on and "-o" or "+o"}) -- (a write that fails is no startup error)
          elseif not setopt(S, n, on) then local a0 = X.shname or "bash" vp.write(2, a0 .. ": line 0: " .. a0 .. ": " .. n .. ": invalid option name\n") return 2 end
        elseif c == "O" then local n = argv[i + 1] i = i + 1 shopts[#shopts + 1] = {n, on}
        elseif c == "s" then stdin = true S.dashs = true
        elseif c == "l" then S.loginsh = true
        elseif c == "i" then if on then S.wantinter = true end
        elseif c == "r" then -- (+r: restricted mode stays off)
        elseif SETO[c] then setopt(S, SETO[c], on)
        else return X.badopt(sub(x, 1, 1) .. c, S) end
      end
      i = i + 1
    elseif x == "--verbose" then setopt(S, "verbose", true) i = i + 1
    elseif match(x, "^%-%-.") then return X.badopt(x, S)
    else break end
    ::nextopt::
  end
  -- (-O, +O: an unknown name is refused, the shell does not start; none: the options listed, as shopt / shopt -p;
  -- restricted_shell is the shell's to say)
  for _, o in ipairs(shopts) do local n, on = o[1], o[2]
    if n == nil then pcall(BB.shopt, S, on and {"shopt"} or {"shopt", "-p"})
    elseif not SHOPTSET[n] then vp.write(2, (X.shname or "bash") .. ": line 0: " .. n .. ": invalid shell option name\n") return 2
    elseif n ~= "restricted_shell" then S.shopt[n] = on if n == "assoc_expand_once" or n == "array_expand_once" then S.shopt.assoc_expand_once = on S.shopt.array_expand_once = on end end end
  if S.loginsh then S.shopt.login_shell = true end
  if S.vars.POSIXLY_CORRECT and not S.opts.posix then setopt(S, "posix", true) end
  X.importfns(S)
  if dashc then
    if not argv[i] then vp.write(2, (X.shname or "bash") .. ": -c: option requires an argument\n") return S.opts.errexit and 1 or 2 end
    S.script = argv[i]
    S.arg0 = argv[i + 1] or S.envargv0 or argv[0] or "bash"
    local r = S.vars.BASH_EXECUTION_STRING if r then r.v = argv[i] end -- (the environment's is replaced, bash)
    S.pos = table.move(argv, i + 2, #argv, 1, {})
    S.mainsrc = "main"
    S.cname = true S.nofile = true
  elseif stdin or not argv[i] then
    S.pos = table.move(argv, i, #argv, 1, {})
    S.arg0 = S.envargv0 or argv[0] or "bash"
    S.forcestdin = true
  else
    S.file = argv[i] S.arg0 = argv[i] S.mainsrc = argv[i] S.shname = argv[0] or "bash"
    S.pos = table.move(argv, i + 1, #argv, 1, {})
  end
  S.argv0pos = table.move(S.pos, 1, #S.pos, 1, {}) -- (BASH_ARGC and BASH_ARGV: the arguments the shell began with)
  return nil
end
-- BASH_ENV: a shell that is not interactive (nor in posix mode) first reads the file it names, its value expanded;
-- with the script's positional parameters. A missing file is passed over without a word (bash 5.2).
local function bashenv(S)
  if S.inter or S.opts.posix then return end
  local v = R.get(S, "BASH_ENV") if not v or v == "" then return end
  local ok, f = pcall(X.wordexp, S, v) if not ok or not f or f == "" then return end
  f = R.tildep(S, f) -- (a leading tilde too, bash)
  if not find(f, "/", 1, true) then f = "./" .. f end -- the name itself, not looked up on PATH
  if not R.source(S, f) then return end
  BB.source(S, {".", f})
end
-- a login shell first reads /etc/profile, then the first of ~/.bash_profile, ~/.bash_login, ~/.profile that is there
-- (not with --noprofile, nor in posix mode); its exit builtin reads ~/.bash_logout. Files not there are passed over
local function readable(f) local st = vp.stat(f) return st and st.type == "f" and vp.access(f, "r") end
-- a fatal expansion error in one (an unbound variable under set -u, ${x?}) ends that file, not the shell: the next
-- file and the command still run (bash)
local function startup(S, f) if not readable(f) then return end
  local ok, e = pcall(BB.source, S, {".", f})
  if not ok then if type(e) == "table" and e.fatal and e.k == "exit" and not S.opts.errexit then S.st = 1 else error(e, 0) end end
  return true end
local function profiles(S)
  if not S.loginsh or S.noprofile or S.opts.posix then return end
  startup(S, "/etc/profile")
  local h = R.get(S, "HOME") if not h or h == "" then return end
  for _, n in ipairs{"/.bash_profile", "/.bash_login", "/.profile"} do if startup(S, h .. n) then break end end
end
-- run by sshd (SSH_CLIENT or SSH2_CLIENT set) or rshd (its input a connected socket): a top-level bash -c that is not
-- interactive, not a login shell and not --norc reads /etc/bash.bashrc and ~/.bashrc (or --rcfile's), as the bash of
-- Debian and openSUSE does (shell.c run_startup_files, SSH_SOURCE_BASHRC); remote `ssh host cmd` sees .bashrc's PATH
local function sshrc(S)
  if S.inter or S.norc or S.loginsh or not S.script or S.sub then return end
  if not (S.vars.SSH_CLIENT or S.vars.SSH2_CLIENT or vp.isnetconn(0)) then return end
  if (tonumber(S.vars.SHLVL and S.vars.SHLVL.v) or 0) >= 2 then return end
  startup(S, "/etc/bash.bashrc")
  local f = S.rcfile if not f then local h = R.get(S, "HOME") f = h and h ~= "" and h .. "/.bashrc" end
  if f then startup(S, f) end
end
local function rcfiles(S)
  if not S.inter then return sshrc(S) end
  if S.opts.posix then
    local e = R.get(S, "ENV") if not e or e == "" then return end
    local ok, f = pcall(X.wordexp, S, e) if ok and f ~= "" then startup(S, f) end return
  end
  if S.loginsh or S.norc then return end
  -- the system's file first, where the distribution has one (Debian, openSUSE, Arch build bash to read it)
  startup(S, "/etc/bash.bashrc")
  if S.rcfile then startup(S, S.rcfile) return end
  local h = R.get(S, "HOME") if h and h ~= "" then startup(S, h .. "/.bashrc") end
end
function X.logout(S)
  if not S.loginsh or (S.subdepth or 0) > 0 or S.loggedout then return end -- (a nested bash is a strand: S.sub)
  S.loggedout = true local h = R.get(S, "HOME") if h and h ~= "" then startup(S, h .. "/.bash_logout") end
end
function X.main(S)
  if S.zsh then X.Z.setup(S) end
  X.dbgsync(S)
  -- no command and no script, standard input and error a terminal: interactive without -i too (bash; a login
  -- shell started by su, sudo -i, login)
  if not S.wantinter and not S.zsh and not S.sub and not S.script and not S.file and vp.isatty(0) and vp.isatty(2) then S.wantinter = true end
  -- -i: interactive. Input from a pipe or a file (or -c): PS1, PS2 and the line echoed as bash's editor would. From a
  -- terminal: its own line editing (the terminal's: erase, kill, word erase), job control as bash's
  if S.wantinter then
    if not S.script and not S.file and vp.isatty(0) and not S.sub then S.tty = true end
    S.inter = true
    if not (S.optoff and S.optoff.histexpand) then S.opts.histexpand = true end -- (set -H, as bash's interactive shell)
    if not S.vars.PS1 then S.vars.PS1 = {v = "\\s-\\v\\$ "} end
    if not S.vars.PS2 then S.vars.PS2 = {v = "> "} end
    -- at a terminal (not --noediting, not TERM=dumb): the line editor (lib/bash/prompt.lua). The history file of every
    -- interactive shell (also --noediting, or -i on a pipe) is ~/.bash_history unless HISTFILE is set (also empty: none),
    -- as bash's; start-up files may change it
    local term = R.get(S, "TERM")
    if S.tty and not S.noediting and term ~= "dumb" then S.editing = true end
    local h = R.get(S, "HOME") if S.vars.HISTFILE == nil and h and h ~= "" then S.vars.HISTFILE = {v = (gsub(h, "/$", "")) .. "/.bash_history"} end
    -- SIGTERM and SIGQUIT are caught and dropped, not ignored: a command started from here has them as they were
    if not S.sub then S.isig = true for _, n in ipairs{15, 3} do if not R.startign(S, n) then vp.trapmask(n, true, false) vp.realtrap(n, "h") end end
      -- a hangup ends it still, but through the runtime: its jobs hear it first (R.main's end)
      if not R.startign(S, 1) then vp.realtrap(1, "h") end end
  end
  -- at a terminal: Ctrl-C cancels the line being typed (R.drops), Ctrl-Z and a background read or write never stop
  -- the shell; commands have the terminal in turn, in groups of their own (vp.jobctl), and a stopped one is a job
  if S.tty then
    if not R.startign(S, 2) then vp.trapmask(2, true, false) vp.realtrap(2, "h") end
    for _, n in ipairs{20, 21, 22} do vp.realtrap(n, "i") end
    if vp.jobctl() then S.prompt = true if not (S.optoff and S.optoff.monitor) then S.opts.monitor = true end end
  end
  -- the main shell catches and drops SIGQUIT in any mode (bash; its subshells and commands have it as it was)
  if not S.sub and not R.startign(S, 3) then S.qign = true vp.trapmask(3, true, false) vp.realtrap(3, "h") end
  -- job control (-i, -m) needs a controlling terminal: without one it is off, and said so (bash)
  if (S.inter or S.opts.monitor) and not S.nojc then
    local f = io.open("/dev/tty") if f then f:close() else
      local st = io.open("/proc/self/stat") local pg = st and match(st:read("a") or "", "%) %S+ %d+ (%d+)") if st then st:close() end
      local a0 = X.shname or "bash" if S.inter then a0 = match(a0, "[^/]*$") end -- (interactive: its base name)
      vp.write(2, a0 .. ": cannot set terminal process group (" .. (pg or "-1") .. "): Inappropriate ioctl for device\n" .. a0 .. ": no job control in this shell\n")
      S.opts.monitor = false S.nojc = true end
  end
  -- (zsh mode reads none of bash's start-up files)
  if not S.zsh then
    profiles(S)
    rcfiles(S)
    bashenv(S)
  end
  if S.script then
    S.mainsrc = S.mainsrc or "main"
    local okp, er = pcall(X.script, S, S.script, S.arg0, false)
    if not okp then error(er, 0) end
    return S.st
  end
  if S.file then
    -- a name without a slash that is not here is looked for on PATH ($0 stays as given)
    if not S.scripttext and not find(S.file, "/", 1, true) and not vp.stat(S.file) then
      for d in ((R.get(S, "PATH") or "") .. ":"):gmatch("([^:]*):") do d = R.tildepath(S, d)
        local q = (d == "" and "." or d) .. "/" .. S.file
        local st = vp.stat(q)
        if st and st.type ~= "d" and vp.access(q, "r") then S.file = q break end -- (a device too: PATH=/dev stdin)
      end
    end
    -- (a failure: 127 for a missing file, 126 for another reason; 1 under -e, bash)
    local function fail(e, n) vp.write(2, e) error({k = "exit", n = S.opts.errexit and 1 or n, err = true}, 0) end
    local s, se = nil, nil
    if not S.scripttext then s, se = vp.stat(S.file) end
    if s and s.type == "d" then fail(S.file .. ": " .. S.file .. ": Is a directory\n", 126) end
    -- a pipe or a device is read a line at a time, as standard input is: what follows is left to the script's reads
    if s and s.type ~= "f" and not S.scripttext then
      local fd, e = R.open(S, S.file, "r")
      if not fd then fail((X.shname or "bash") .. ": " .. S.file .. ": " .. tostring(e == true and "denied by policy" or e) .. "\n", 126) end
      local h = vp.save(fd) vp.close(fd)
      if not h then fail((X.shname or "bash") .. ": " .. S.file .. ": cannot open\n", 126) end
      S.mainsrc = X.fullsrc(S, S.file)
      return X.script(S, "", S.mainsrc, nil, nil, X.linesrc(S, h))
    end
    local t, e, rf = S.scripttext, nil, nil
    if not t then t, e, rf = R.source(S, S.file) end
    S.scripttext = nil
    if not t then
      e = tostring(e or se or "No such file or directory")
      fail((rf and S.file or X.shname or "bash") .. ": " .. S.file .. ": " .. e .. "\n", e == "No such file or directory" and 127 or 126) -- (opened, then a read failed: the file names it)
    end
    -- a NUL in the first line, within its first 80 bytes, makes it a binary file; NULs elsewhere are dropped
    local z = find(t, "%z") if z then
      local nl = find(t, "\n", 1, true)
      if z <= 80 and (not nl or z < nl) then vp.write(2, S.file .. ": " .. S.file .. ": cannot execute binary file\n") error({k = "exit", n = 126, err = true}, 0) end
      t = gsub(t, "%z", "") end
    S.mainsrc = X.fullsrc(S, S.file) -- (-O bash_source_fullpath: its real path, $0 as given)
    return X.script(S, t, S.mainsrc)
  end
  -- standard input: a line at a time, each complete command run before the next line is read (bash), so that
  -- the script's own reads, and its children's, get the lines after it. A file is read a block at a time and
  -- the offset set back to just past the line; a pipe is read a byte at a time.
  S.mainsrc = "main"
  if not S.inter then S.nofile = true end
  if S.inter then return X.interact(S, X.linesrc(S, 0, true)) end
  return X.script(S, "", S.arg0, nil, nil, X.linesrc(S, 0)) -- the parser asks for each line as it needs it
end
-- the lines of a script read from fd (standard input, a pipe, a device), one at a time; raw: as read, for the
-- interactive reader
function X.linesrc(S, fd, raw)
  local seekable = vp.seek(fd, 0, "cur") ~= nil
  local line
  -- a read a signal interrupted is tried again once its trap has run (an interactive shell catches TERM); a read
  -- that fails ends a script file with the error, as bash's does (on standard input it is the end)
  local function rd(n) while true do local d, e, no = vp.read(fd, n) if d or no ~= 4 then
    if not d and e and fd ~= 0 then vp.write(2, (X.shname or "bash") .. ": " .. tostring(e) .. "\n") error({k = "exit", n = 126, err = true}, 0) end
    return d, e end R.checksig(S) end end
  local function line1()
    if seekable then
      local d = rd(4096) if not d or d == "" then return nil end
      local e = find(d, "\n", 1, true)
      if not e then local more = line1() return more and d .. more or d end
      if e < #d then vp.seek(fd, e - #d, "cur") d = sub(d, 1, e) end
      return d
    end
    local o = {}
    while true do local c = rd(1) if not c or c == "" then break end o[#o + 1] = c if c == "\n" then break end end
    return #o > 0 and concat(o) or nil
  end
  line = function() local l = line1() return l and (gsub(l, "%z", "")) end -- NUL bytes are dropped
  if raw then return line end
  -- (a last line without its newline is read as a line: the parser sees it end as bash's reader gives it)
  return function() local l = line() if l and sub(l, -1) ~= "\n" and sub(l, -1) ~= "\\" then l = l .. "\n" end return l end -- (a backslash there stays one)
end
-- interactive input: PS1 where a command starts, PS2 for the rest. At a terminal with the line editor (S.editing) the
-- line is the editor's (lib/bash/prompt.lua), which draws the prompt; else the terminal's own line editing (canonical
-- mode: erase, kill, word erase) or a pipe or file, after the prompt is written; from a pipe or a file the line read is
-- echoed after the prompt as bash's line editor does (not with --noediting). Errors end the command, not the shell; at
-- the end of the input "exit". The history list is read from HISTFILE at the start and written to it at the end
function X.interact(S, line)
  local echo, eof = not S.noediting and not S.tty, false -- (a terminal echoes what is typed itself)
  local tty = S.tty and require("dtty")
  local edit = S.editing and R.need("../bash/prompt").reader(S, {builtins = X.cgnames(), keywords = X.CGKEYWORDS}, histwords)
  local eofs = 0
  local function readline(fresh)
    if eof then return nil end
    -- PROMPT_COMMAND (a string, or an array's elements in turn) before PS1; $? stays as it was
    local pc = fresh and S.vars.PROMPT_COMMAND
    if pc then local st = S.st
      local l = pc.a and {} or {pc.v}
      if pc.a then local ks = {} for k in pairs(pc.a) do ks[#ks + 1] = k end sort(ks) for _, k in ipairs(ks) do l[#l + 1] = pc.a[k] end end
      for _, c in ipairs(l) do if c and c ~= "" then S.st = st pcall(X.eval, S, c, "trap") end end -- (each sees $? as it was)
      S.st = st end
    local ps = R.get(S, fresh and "PS1" or "PS2")
    if tty then tty.sane(0) end -- (a program that ended may have left it in raw mode)
    local l
    -- (the prompt expanded once: the editor draws it again as it is)
    if edit then l = edit(ps and ps ~= "" and X.prompt(S, ps, true) or "")
    else if ps and ps ~= "" then vp.write(2, X.prompt(S, ps)) end l = line() end
    -- set -o ignoreeof (IGNOREEOF=N, 10 when not a number): an end of input where a command starts is ignored N times
    -- in a row, as bash
    if not l and fresh then local r = S.vars.IGNOREEOF or S.vars.ignoreeof
      if r and r.v ~= nil then local n = math.tointeger(tonumber(r.v)) or 10
        if eofs < n then eofs = eofs + 1 vp.write(2, "Use \"exit\" to leave the shell.\n") return "\n" end end end
    -- (a stopped job: the end of input is an exit that is said no to once, as bash's)
    if not l and fresh and R.stoppedjobs(S, S.loginsh and "logout\n" or "exit\n", true) then return "\n" end
    if not l then eof = true return nil end
    eofs = 0
    if echo then vp.write(2, sub(l, -1) == "\n" and l or l .. "\n") end
    return l
  end
  local stack
  local function more(fresh, context, pending)
    if fresh or not stack then stack = {} end
    -- A comment or blank has no compiled command to finish its entry before the next pasted line or prompt.
    if edit and fresh and X.ibuf and (match(X.ibuf[1], "^%s*#") or not find(X.ibuf[1], "%S")) then X.histadd(S) end
    local l = pending and pending()
    if not l then
      pending = nil
      l = readline(fresh)
      if not l then return nil end
      -- Let the parser group pasted lines into complete history entries.
      if edit and find(l, "\n.+") then
        pending = l:gmatch("[^\n]*\n")
        l = pending()
      end
    end
    -- set -H: history expansion; the expanded line is shown, kept and run; one that fails is dropped whole
    if S.opts.histexpand and context ~= "here" and (#stack > 0 or find(l, "[!^]") or find(l, "$(", 1, true)) then local x, pr, ch = X.histexp(S, l, context, stack)
      if not x then vp.write(2, X.prefix(S) .. pr .. "\n") X.ibuf = nil S.st = 1 return "\n" end
      if ch then vp.write(2, sub(x, -1) == "\n" and x or x .. "\n") end
      if pr then if X.histpush(S, (gsub(x, "\n$", ""))) then S.histnew = (S.histnew or 0) + 1 end X.ibuf = nil return "\n", pending end
      l = x end
    local b = X.ibuf or {} X.ibuf = b
    -- Preserve the newlines inside a pasted command, including quotes and comments.
    if pending then b.paste = true end
    b[#b + 1] = l
    return l, pending
  end
  X.imore = more -- (not in S: strands copy S)
  S.hist = S.hist or {}
  if not (S.optoff and S.optoff.history) then S.opts.history = true end
  X.histload(S)
  -- the history is written however the shell ends: the end of the input, exit, a hangup
  local ok, e = pcall(X.script, S, "", S.arg0, nil, nil, more)
  if not ok then pcall(X.histsave, S) error(e, 0) end
  vp.write(2, S.loginsh and "logout\n" or "exit\n")
  X.logout(S)
  X.histsave(S)
  return S.st
end
-- a script file run as a new bash process would be (shebang)
function X.badshebang(o)
  return o ~= "--login" and o ~= "-login" and (not match(o, "^[-+][%a]+$") or match(o, "[ciosO]") or LONGOPT[sub(o, 2)])
end
function X.runfile(S)
  -- The kernel passes one option word. Keep the script and its arguments out of option parsing.
  local o = S.sbopt S.sbopt = nil
  if o and o ~= "" and o ~= "-" and o ~= "--" then
    if X.badshebang(o) then
      say(S, o .. ": shebang option not supported") return 2
    end
    local r = X.args(S, table.move(S.pos, 1, #S.pos, 4, {o, "--", S.file}))
    if r then return r end
  else
    X.init(S)
    X.importfns(S)
    S.mainsrc = S.file
  end
  return R.main(S)
end
-- `bash ...` from bash: a fresh bash state in a strand
function X.bashcmd(S, a)
  -- (the environment a command would get: exported functions, an exported dynamic variable's value, a function's
  -- locals as they hide or not; then what a shell sets at startup)
  local N = R.envstate(S) R.startvars(N, S.cwd)
  if S.cmdpath then N.vars._ = {v = S.cmdpath, x = true} end -- the path it was invoked by, as bash passes it (R.exec)
  N.pid = S.pid N.ppid = X.bashpid(S)
  -- as typed: messages under -c name it, $BASH is found on PATH; or what exec -a / -l gave it (an exec in a strand,
  -- which runs it here)
  local argv = {[0] = S.execopt and S.execopt.a0 or a[1] or "bash"}
  for i = 2, #a do argv[#argv + 1] = a[i] end
  N.bargv = argv
  local id = R.strand(N, R.worker'local S=... R.bx.newpid(S, S.bargv) local r=R.bx.args(S,S.bargv) if r then return r end S.bargv=nil return R.main(S)')
  local st = R.waitfor(S, id)
  if S.wsig then X.sigreport(S, id, S.wsig, S.wcore, S.bashcmd or concat(a, " ")) end
  return st
end
-- ps: strands and utilities are threads of this process, invisible to the system's ps. The built-in one stands in
-- for /usr/bin/ps for `ps -A|-e [-o pid,ppid,args...]`: it shows the runtime's own table (a strand by its thread
-- id, which is its $BASHPID; a process by its pid; each under its real parent) and the other processes from /proc.
-- Any other call goes to the system's ps.
local PSF = {pid = "PID", ppid = "PPID", args = "COMMAND", cmd = "CMD", command = "COMMAND", comm = "COMMAND"}
-- `-o name=` gives the column an empty header (or the text after `=`); a header line of empty headers is left out.
-- `-p LIST` (or `--pid`) selects processes by id; otherwise `-A`/`-e` selects all.
local function psparse(a)
  local all, cols, heads, pids = false, nil, {}, nil
  local i = 2
  local function addpids(x)
    pids = pids or {}
    for n in x:gmatch("[^,%s]+") do
      local v = tointeger(tonumber(n)) if not v then return false end pids[v] = true
    end
    return true
  end
  while a[i] do
    local x = a[i]
    if x == "-A" or x == "-e" then all = true
    elseif x == "-p" or x == "--pid" then
      i = i + 1 if not a[i] or not addpids(a[i]) then return nil end
    elseif x:match("^%-p%d") then if not addpids(x:sub(3)) then return nil end
    elseif x == "-o" or x:match("^%-[Ae]o$") then
      if x ~= "-o" then all = true end
      i = i + 1 if not a[i] then return nil end
      cols = cols or {}
      local c, h = a[i]:match("^([%w]+)=(.*)$")
      if c then
        if not PSF[c] then return nil end
        cols[#cols + 1] = c heads[#cols] = h
      else
        for c in a[i]:gmatch("[^,%s]+") do if not PSF[c] then return nil end cols[#cols + 1] = c end
      end
    else return nil end
    i = i + 1
  end
  -- the default columns (TTY, TIME) are the system's ps's
  if not (all or pids) or not cols then return nil end
  return cols, heads, not all and pids or nil
end
local function slurp(p) local f = io.open(p, "rb") if not f then return nil end local t = f:read("a") f:close() return t end
local function pslist()
  local rows, seen = {}, {}
  local me = select(2, vp.self())
  local self = (slurp("/proc/self/cmdline") or ""):gsub("%z$", ""):gsub("%z", " ")
  local byid, procs = {}, vp.procs() -- once: other member processes are asked for their rows
  for _, p in ipairs(procs) do byid[p[1]] = p end
  for _, p in ipairs(procs) do
    local name = p[4]
    if p[3] == "proc" then name = (slurp("/proc/" .. p[1] .. "/cmdline") or ""):gsub("%z$", ""):gsub("%z", " ") end
    -- a subshell is a copy of the shell it came from: it shows that shell's command line
    local q, n = p, 0
    while name == "" and q and n < 64 do q = byid[q[2]] n = n + 1 name = q and q[4] or "" end
    if name == "" and p[5] then name = (slurp("/proc/" .. p[5] .. "/cmdline") or ""):gsub("%z$", ""):gsub("%z", " ") end -- another member's subshell: that process's line
    if name == "" then name = self end
    local comm = (p[3] == "proc" or p[1] == me) and (slurp("/proc/" .. p[1] .. "/comm") or ""):gsub("\n$", "") or nil -- (this process: its own name, which an exec may have made the utility's)
    rows[#rows + 1] = {p[1], p[2], name, comm ~= "" and comm or nil} seen[p[1]] = true
  end
  seen[me] = true
  for _, e in ipairs(vp.readdir("/proc") or {}) do
    local pid = tointeger(tonumber(e))
    if pid and not seen[pid] then
      local st = slurp("/proc/" .. pid .. "/stat")
      local comm, pp
      if st then comm, pp = st:match("^%d+ %((.*)%) %S+ (%d+)") end
      if pp then
        local cl = (slurp("/proc/" .. pid .. "/cmdline") or ""):gsub("%z$", ""):gsub("%z", " ")
        rows[#rows + 1] = {pid, tointeger(tonumber(pp)), cl ~= "" and cl or "[" .. comm .. "]", comm}
      end
    end
  end
  sort(rows, function(x, y) return x[1] < y[1] end)
  return rows
end
function X.pscmd(S, a, ext)
  local cols, heads, pids = psparse(a)
  if not cols then
    if ext then return R.exec(S, a, nil, "util", {"external", ext}) end -- authorized as the system's ps, held
    vp.write(2, "ps: option not supported by the built-in ps (and no external ps found)\n") return 2
  end
  -- as procps: control characters in a command line show as ?, one process per line
  local function clean(x) return (x:gsub("[%c\127]", "?")) end
  local function cell(c, r) if c == "pid" then return r[1] elseif c == "ppid" then return r[2] elseif c == "comm" then return clean(r[4] or (r[3]:match("^(%S+)") or ""):match("([^/]*)$")) end return clean(r[3]) end
  local o = {}
  local function line(get)
    local f = {}
    for k, c in ipairs(cols) do local v = tostring(get(c, k)) f[k] = (c == "pid" or c == "ppid") and string.format("%7s", v) or v end
    o[#o + 1] = table.concat(f, " ") .. "\n"
  end
  local named = false
  for k, c in ipairs(cols) do if heads[k] ~= "" then named = true end end
  if named then line(function(c, k) return heads[k] or PSF[c] end) end
  local st = pids and 1 or 0
  for _, r in ipairs(pslist()) do
    if not pids or pids[r[1]] then line(function(c) return cell(c, r) end) st = 0 end
  end
  out(table.concat(o))
  return st
end
return X
