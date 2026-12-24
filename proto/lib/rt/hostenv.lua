-- SPDX-License-Identifier: MIT
-- rt/hostenv.lua: the environment of the host's program that untrusted code reaches through a call which our utility
-- does not support (R.nohost, lib/rt/policy.lua). lib/rt/starts.lua refuses the calls that start a command of the
-- script's; the others may still start a program by its name (tar -z: gzip) or load code that a variable names
-- (OPENSSL_CONF in a sort linked with OpenSSL). So PATH is the system's directories whatever the script made of it: a
-- look at its PATH before the start could not hold, another job may put a gzip there meanwhile. And the program gets
-- the variables named here, no others: a variable is on the list when no program we may hand a call to runs or loads
-- what it names. (Not "what this process started with" for the others: for a nested session that is the script's.)
local R = R

local PATH = "/usr/bin:/bin:/usr/sbin:/sbin"
local KEPT = {}
for name in ([[
  HOME USER LOGNAME PWD OLDPWD SHLVL _
  LANG LANGUAGE TZ TERM TERMINFO TERMINFO_DIRS COLUMNS LINES
  COLORTERM NO_COLOR CLICOLOR CLICOLOR_FORCE LS_COLORS GREP_COLOR GREP_COLORS JQ_COLORS
  POSIXLY_CORRECT _POSIX2_VERSION BLOCK_SIZE BLOCKSIZE DF_BLOCK_SIZE DU_BLOCK_SIZE LS_BLOCK_SIZE
  TIME_STYLE QUOTING_STYLE TABSIZE SIMPLE_BACKUP_SUFFIX VERSION_CONTROL SOURCE_DATE_EPOCH
  PS_FORMAT PS_PERSONALITY CMD_ENV MAGIC MANPATH MANSECT BC_ENV_ARGS BC_LINE_LENGTH
  TAR_OPTIONS TAPE ZIP ZIPOPT UNZIP
  GZIP BZIP BZIP2 XZ_OPT XZ_DEFAULTS LZMA_OPT ZSTD_CLEVEL ZSTD_NBTHREADS
]]):gmatch("%S+") do KEPT[name] = true end
-- (TAR_OPTIONS, TAPE, ZIP and ZIPOPT: starts.lua reads them as it reads the arguments)

-- extra: what the command gets beside the shell's variables (R.environ) -> the same for the host's program: PATH, and
-- false for each variable it does not get
return function(S, extra)
  local out = {}
  for name, value in pairs(extra or {}) do out[name] = value end
  for _, entry in ipairs(R.environ(S, extra)) do
    local name = entry:match("^[^=]*")
    if not KEPT[name] and not name:match("^LC_[A-Z]+$") then out[name] = false end
  end
  out.PATH = PATH
  out["BASH_FUNC_*"] = false -- (nor the session's start values of such names)
  return out
end
