-- SPDX-License-Identifier: MIT
-- codecs of the dsh library (spec/16 §6.1): base64, base64url, hex, CRC-32. MIT
-- Pure: lib/rt/dshcore.lua loads it on first use (M.ext("codec")), in the script's own state at level 3. Decoders are
-- strict: a bad character, wrong padding or a blank is a ParseFailure naming its offset (0-based), never skipped.
local byte, char, concat, sub = string.byte, string.char, table.concat, string.sub
return function(M)
  local fail = M.fail
  local STD = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
  local URL = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
  local function tables(alpha) local enc, dec = {}, {}
    for i = 1, 64 do local c = sub(alpha, i, i) enc[i - 1] = c dec[byte(c)] = i - 1 end return enc, dec end
  local SE, SD = tables(STD)
  local UE, UD = tables(URL)
  -- s -> base64 text; url: the URL alphabet and no padding (RFC 4648 §5, as tokens and JWTs use it)
  local function enc64(s, url)
    local E = url and UE or SE
    M.room((#s + 2) // 3 * 4, url and "toBase64Url" or "toBase64")
    local o, k, n = {}, 0, #s
    local full = n - n % 3
    for i = 1, full, 3 do local a, b, c = byte(s, i, i + 2) local v = a << 16 | b << 8 | c
      k = k + 1 o[k] = E[v >> 18] .. E[v >> 12 & 63] .. E[v >> 6 & 63] .. E[v & 63] end
    if n - full == 1 then local v = byte(s, n) << 16 k = k + 1 o[k] = E[v >> 18] .. E[v >> 12 & 63] .. (url and "" or "==")
  elseif n - full == 2 then
    local a, b = byte(s, n - 1, n)
    local v = a << 16 | b << 8 k = k + 1 o[k] = E[v >> 18] .. E[v >> 12 & 63] .. E[v >> 6 & 63] .. (url and "" or "=")
  end
    return concat(o) end
  local function what(c) if c == " " or c == "\t" or c == "\n" or c == "\r" then return "a blank" end
    if c:find("^[%g]$") then return "'" .. c .. "'" end return ("the byte 0x%02X"):format(byte(c)) end
  -- base64 text -> bytes. Standard: padded to a multiple of 4. URL: padding may be left out, and if given it is whole.
  -- The unused low bits of the last character must be 0 (one text per value).
  local function dec64(s, url)
    local name = url and "fromBase64Url" or "fromBase64"
    local D = url and UD or SD
    local n = #s
    local pad = 0
    if sub(s, n, n) == "=" then pad = sub(s, n - 1, n - 1) == "=" and 2 or 1 end
    local body = n - pad
    for i = 1, body do local c = byte(s, i) if not D[c] then local ch = sub(s, i, i)
        M.pfail("base64", name .. ": " .. what(ch) .. " at offset " .. (i - 1) .. " is not a base64" .. (url and "url" or "") .. " character" ..
          (ch == "=" and "; '=' pads only the end" or url and (ch == "+" or ch == "/") and "; this is standard base64: s.fromBase64()" or
           not url and (ch == "-" or ch == "_") and "; this is base64url: s.fromBase64Url()" or
           what(ch) == "a blank" and "; remove blanks and line breaks first: s.replace(re { \\s }, \"\")" or "")) end end
    if pad > 0 and n % 4 ~= 0 then M.pfail("base64", name .. ": the padding at offset " .. body .. " does not end a group of 4 characters") end
    if not url and n % 4 ~= 0 then
      M.pfail("base64", name .. ": " .. n .. " characters, not a multiple of 4"
          .. (n % 4 ~= 1 and "; base64 without padding is s.fromBase64Url() (URL alphabet)" or ""))
    end
    if body % 4 == 1 then M.pfail("base64", name .. ": a lone character at offset " .. (body - 1) .. " is not a whole byte") end
    if pad > 0 and (4 - body % 4) % 4 ~= pad then M.pfail("base64", name .. ": wrong padding at offset " .. body) end
    M.room(body * 3 // 4, name)
    local o, k = {}, 0
    local full = body - body % 4
    for i = 1, full, 4 do local a, b, c, d = byte(s, i, i + 3) local v = D[a] << 18 | D[b] << 12 | D[c] << 6 | D[d]
      k = k + 1 o[k] = char(v >> 16, v >> 8 & 255, v & 255) end
    local r = body - full
    if r == 2 then local a, b = byte(s, full + 1, full + 2) local v = D[a] << 18 | D[b] << 12
      if v & 0xFFFF ~= 0 then
        M.pfail("base64", name .. ": the character at offset " .. (full + 1) .. " has bits set past the data (not the canonical text)")
      end
      k = k + 1 o[k] = char(v >> 16)
    elseif r == 3 then local a, b, c = byte(s, full + 1, full + 3) local v = D[a] << 18 | D[b] << 12 | D[c] << 6
      if v & 0xFF ~= 0 then M.pfail("base64", name .. ": the character at offset " .. (full + 2) .. " has bits set past the data (not the canonical text)") end
      k = k + 1 o[k] = char(v >> 16, v >> 8 & 255) end
    return concat(o) end
  local HEX = {} for i = 0, 255 do HEX[char(i)] = ("%02x"):format(i) end
  local function tohex(s) M.room(#s * 2, "toHex") return (s:gsub(".", HEX)) end
  local function fromhex(s)
    local p = s:find("[^%x]") if p then M.pfail("hex", "fromHex: " .. what(sub(s, p, p)) .. " at offset " .. (p - 1) .. " is not a hex digit") end
    if #s % 2 == 1 then M.pfail("hex", "fromHex: an odd number of hex digits (" .. #s .. ")") end
    return (s:gsub("%x%x", function(h) return char(tonumber(h, 16)) end)) end
  -- CRC-32 (ISO-HDLC, as zlib, Python's zlib.crc32 and Kotlin's CRC32): an Int
  local CRC = {} for i = 0, 255 do local c = i for _ = 1, 8 do if c & 1 == 1 then c = 0xEDB88320 ~ (c >> 1) else c = c >> 1 end end CRC[i] = c end
  local function crc32(s)
    local c = 0xFFFFFFFF
    for i = 1, #s, 8 do local a, b, d, e, f, g, h, j = byte(s, i, i + 7)
      c = CRC[(c ~ a) & 255] ~ (c >> 8)
      if b then c = CRC[(c ~ b) & 255] ~ (c >> 8) end
      if d then c = CRC[(c ~ d) & 255] ~ (c >> 8) end
      if e then c = CRC[(c ~ e) & 255] ~ (c >> 8) end
      if f then c = CRC[(c ~ f) & 255] ~ (c >> 8) end
      if g then c = CRC[(c ~ g) & 255] ~ (c >> 8) end
      if h then c = CRC[(c ~ h) & 255] ~ (c >> 8) end
      if j then c = CRC[(c ~ j) & 255] ~ (c >> 8) end end
    return c ~ 0xFFFFFFFF end
  -- the same bytes in constant time for their length: no early exit on the first difference
  local function ctequal(a, b) if #a ~= #b then return false end local d = 0 for i = 1, #a do d = d | (byte(a, i) ~ byte(b, i)) end return d == 0 end
  return {enc64 = enc64, dec64 = dec64, tohex = tohex, fromhex = fromhex, crc32 = crc32, ctequal = ctequal}
end
