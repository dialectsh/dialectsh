-- SPDX-License-Identifier: MIT
-- Originally written by Jan Kotek for Appubox.
-- clilib.text: quoting, numbers, error wording, width. Byte-safe; only quote() uses the locale (clilib.locale). Needs
-- clilib.target only for width().
local M = {}

-- one argument for a POSIX shell. Only for text that a person or another shell will read: children get argv arrays.
function M.sh(s)
  if s:find("\0", 1, true) then error("a shell word cannot contain a NUL byte", 2) end
  if s ~= "" and not s:find("[^%w_@%%+=:,./-]") then return s end
  return "'" .. s:gsub("'", "'\\''") .. "'"
end
function M.sh_join(argv) local t = {}; for i, a in ipairs(argv) do t[i] = M.sh(a) end return table.concat(t, " ") end

-- control bytes as gnulib's C-locale escapes show them (name() below)
local ESC = { ["\a"] = "\\a", ["\b"] = "\\b", ["\f"] = "\\f", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t", ["\v"] = "\\v", ["\\"] = "\\\\", ["'"] = "\\'" }
-- gnulib's quote() as clilib.quote has it, in the locale the program runs in (setlocale(LC_ALL, "")): 'a\nb' and
-- octal escapes in C, curly quotes and printable characters as they are in C.UTF-8; u = true/false overrides the locale.
-- For messages: a hostile name cannot drive the terminal.
function M.quote(s, u)
  if u == nil then u = require("clilib.locale").codeset() == "UTF-8" end
  return require("clilib.quote").quote(s, u)
end

-- a file name in a message, as coreutils' quotef() prints it in a UTF-8 locale: bare when harmless, else quoted so that it
-- can be pasted into a shell ('a'$'\n''b')
function M.name(s)
  local plain = s ~= "" and not s:find("[%c !\"$&'()*;<=>?%[\\^`|:]") and not s:find("^[#~]") and s ~= "{" and s ~= "}"
  local out, esc, i, any = { "'" }, false, 1, false
  while i <= #s do
    local c = s:sub(i, i)
    if c >= "\128" then                       -- one valid UTF-8 character that is not a C1 control, else a byte
      local n = utf8.len(s, i, i) and utf8.offset(s, 2, i) - i or 1
      local cp = n > 1 and utf8.codepoint(s, i)
      if cp and cp > 0x9f then c = s:sub(i, i + n - 1) end
    end
    local e = #c == 1 and (c:find("%c") or c >= "\128")
    if e then
      plain = false; any = true
      if not esc then out[#out + 1] = "'$'"; esc = true end
      out[#out + 1] = ESC[c] or ("\\%03o"):format(c:byte())
    elseif c == "'" then out[#out + 1] = "'\\''"; esc = false
    else
      if esc then out[#out + 1] = "''"; esc = false end
      out[#out + 1] = c
    end
    i = i + #c
  end
  if not any and s:find("'", 1, true) and not s:gsub("^[#~]", ""):find("[^%w %%+,./:%]_@'\128-\255-]") then return '"' .. s .. '"' end
  return plain and s or table.concat(out) .. "'"
end

-- whole numbers as strtol without its leniency: no blanks, no 0x, no 1e3, no overflow.  -> integer | nil, message
function M.int(s, min, max)
  local d = s:match("^[+-]?(%d+)$")
  if not d then return nil, "invalid number " .. M.quote(s) end
  local neg = s:byte() == 45
  local n = 0
  for c in d:gmatch(".") do
    local k = c:byte() - 48
    if neg then
      if n < (math.mininteger + k) // 10 + ((math.mininteger + k) % 10 ~= 0 and 1 or 0) then return nil, M.quote(s) .. " is too large" end
      n = n * 10 - k
    else
      if n > (math.maxinteger - k) // 10 then return nil, M.quote(s) .. " is too large" end
      n = n * 10 + k
    end
  end
  if min and n < min or max and n > max then return nil, "number " .. M.quote(s) .. " is out of range" end
  return n
end

-- SIZE as coreutils: NUMBER then K, KiB, M ... (1024) or KB, MB ... (1000), k = K, b = 512 (dd/head), B alone = 1
local POW = { K = 1, M = 2, G = 3, T = 4, P = 5, E = 6 }
function M.size(s)
  local d, suf = s:match("^(%d+)(%a*)$")
  if not d then return nil, "invalid number " .. M.quote(s) end
  local n, msg = M.int(d); if not n then return nil, msg end
  local mul = 1
  if suf == "b" then mul = 512
  elseif suf ~= "" and suf ~= "B" then
    local p, kind = suf:match("^(.)(.*)$")
    local e = POW[p == "k" and "K" or p == "m" and "M" or p]
    if not e or not (kind == "" or kind == "B" or kind == "iB") then return nil, "invalid suffix in number " .. M.quote(s) end
    mul = math.tointeger((kind == "B" and 1000 or 1024) ^ e)
  end
  if n ~= 0 and n > math.maxinteger // mul then return nil, M.quote(s) .. " is too large" end
  return n * mul
end

-- what Debian prints for an errno, where Bionic or musl word it differently (Linux generic errno numbers)
local GLIBC = { [1] = "Operation not permitted", [2] = "No such file or directory", [3] = "No such process", [4] = "Interrupted system call",
  [5] = "Input/output error", [7] = "Argument list too long", [8] = "Exec format error", [9] = "Bad file descriptor", [10] = "No child processes",
  [11] = "Resource temporarily unavailable", [12] = "Cannot allocate memory", [13] = "Permission denied", [16] = "Device or resource busy",
  [17] = "File exists", [18] = "Invalid cross-device link", [20] = "Not a directory", [21] = "Is a directory", [22] = "Invalid argument",
  [24] = "Too many open files", [25] = "Inappropriate ioctl for device", [26] = "Text file busy", [27] = "File too large",
  [28] = "No space left on device", [29] = "Illegal seek", [30] = "Read-only file system", [31] = "Too many links", [32] = "Broken pipe",
  [36] = "File name too long", [38] = "Function not implemented", [39] = "Directory not empty", [40] = "Too many levels of symbolic links",
  [95] = "Operation not supported", [110] = "Connection timed out", [111] = "Connection refused", [116] = "Stale file handle", [122] = "Disk quota exceeded" }
function M.errno(code, fallback) return GLIBC[code] or fallback or ("error " .. tostring(code)) end

-- display cells. The minimal target knows ASCII only and raises an error for anything else (never a wrong count).
function M.width(s) return require("clilib.target").width(s) end
return M
