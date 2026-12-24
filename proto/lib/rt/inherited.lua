-- SPDX-License-Identifier: MIT
-- rt/inherited.lua: what bash and zsh make of the environment's value of a variable the shell keeps itself.
-- The value of such a name is the shell's own from the start: a parent's `export RANDOM` would otherwise give all its
-- children one fixed number, and the text would be evaluated as arithmetic where the shell reads a number.
local R = R
local X = R.need("bash")
local tointeger = math.tointeger
local match = string.match
local dfs = package.preload["dfs"]("dfs")

local M = {}

-- the value is dropped, the export kept
local BASHOWN = {"LINENO", "EPOCHSECONDS", "EPOCHREALTIME"}
-- so, and children do not get it until the shell exports the name itself ("given": R.environ passes these over)
local BASHQUIET = {"RANDOM", "SRANDOM", "BASHPID", "BASH_SUBSHELL", "BASH_COMMAND", "BASH_MONOSECONDS", "HISTCMD"}

-- forgets the environment's variable n: its value, or nil when it gave none
local function take(S, n)
  local r = S.vars[n]
  if not (r and r.x) then return nil end
  S.vars[n] = nil
  return tostring(r.v or "")
end
local function own(S, names, export)
  for _, n in ipairs(names) do
    if take(S, n) then
      S.dynx = S.dynx or {}
      S.dynx[n] = export
    end
  end
end

function M.bash(S)
  own(S, BASHOWN, true)
  own(S, BASHQUIET, "given")
  take(S, "BASH_VERSINFO")
  S.vars.COMP_WORDBREAKS = {v = X.WORDBREAKS}
  -- (SECONDS counts on from a decimal number, blanks around it allowed; from anything else, from 0)
  local s = take(S, "SECONDS")
  if s then
    S.secbase = tointeger(tonumber(match(s, "^%s*([-+]?%d+)%s*$") or "0")) or 0
    S.dynx = S.dynx or {}
    S.dynx.SECONDS = true
  end
end

-- a bash that is not interactive has no prompts: the environment's PS1 and PS2 are unset, so a start-up file's
-- `[ -z "$PS1" ] && return` ends it
function M.noprompts(S)
  for _, n in ipairs({"PS1", "PS2"}) do take(S, n) end
end

-- zsh: names whose value is always the shell's own
local ZSHOWN = {"path", "fpath", "cdpath", "manpath", "pipestatus", "status", "UID", "EUID", "GID", "EGID",
  "ERRNO", "TTYIDLE", "ZSH_SUBSHELL", "ZSH_EVAL_CONTEXT", "zsh_eval_context", "ZSH_ARGZERO", "funcstack"}
-- zsh's integers: the number the environment's text begins with, else 0
local ZSHINT = {"HISTSIZE", "SAVEHIST", "COLUMNS", "LINES", "FUNCNEST", "KEYTIMEOUT"}
local function leading(s) return tointeger(tonumber(match(s, "^%s*([-+]?%d+)") or "0")) or 0 end

-- ids: the process's {UID, EUID, GID, EGID}, as text
function M.zsh(S, ids)
  S.dynx = S.dynx or {}
  -- (RANDOM: the environment's number is the seed)
  local seed, secs = take(S, "RANDOM"), take(S, "SECONDS")
  if seed then
    S.rseed = leading(seed) & 0x7fffffff
    S.rcur = S.rseed
    S.dynx.RANDOM = true
  end
  if secs then
    S.secbase = leading(secs)
    S.dynx.SECONDS = true
  end
  own(S, BASHOWN, true)
  own(S, BASHQUIET, "given")
  for _, n in ipairs(ZSHOWN) do take(S, n) end
  for n, id in pairs(ids) do S.vars[n] = {v = id, i = true} end
  local user = S.vars.USERNAME and ids.UID and dfs.username(tointeger(ids.UID))
  if user then S.vars.USERNAME = {v = user} end
  for _, n in ipairs(ZSHINT) do
    local r = S.vars[n]
    if r and r.x then
      r.v = tostring(leading(tostring(r.v or "")))
      r.i = true
    end
  end
end
return M
