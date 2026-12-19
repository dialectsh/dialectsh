-- SPDX-License-Identifier: MIT
-- rt/vbytes.lua: nu characters and byte encodings. Loaded by rt/vcmds.lua.
local H = R.need("vcommon")
local N, throw, fail, list, rec, rset = H.N, H.throw, H.fail, H.list, H.rec, H.rset
local mtype, concat, C, def, noconv, badinput = H.mtype, H.concat, H.C, H.def, H.noconv, H.badinput
local val = H.val

-- char's names (nu 0.117's char -l): name, code points, aliases; char -l shows a control character as ""
local CHARS = {
  {"nul", {0}, "null_byte zero_byte"}, {"newline", {10}, "enter nl line_feed lf"}, {"carriage_return", {13}, "cr"},
  {"crlf", {13, 10}, ""}, {"tab", {9}, ""}, {"sp", {32}, "space"}, {"pipe", {0x7c}, ""},
  {"left_brace", {0x7b}, "lbrace"}, {"right_brace", {0x7d}, "rbrace"}, {"left_paren", {0x28}, "lp lparen"},
  {"right_paren", {0x29}, "rparen rp"}, {"left_bracket", {0x5b}, "lbracket"}, {"right_bracket", {0x5d}, "rbracket"},
  {"single_quote", {0x27}, "squote sq"}, {"double_quote", {0x22}, "dquote dq"}, {"forward_slash", {0x2f}, "slash fslash"},
  {"back_slash", {0x5c}, "bslash"}, {"path_sep", {0x2f}, "psep separator"}, {"eol", {10}, "lsep line_sep"},
  {"esep", {0x3a}, "env_sep"}, {"tilde", {0x7e}, "twiddle squiggly home"}, {"hash", {0x23}, "hashtag pound_sign sharp root"},
  {"nf_branch", {0xe0a0}, ""}, {"nf_segment", {0xe0b0}, "nf_left_segment"}, {"nf_left_segment_thin", {0xe0b1}, ""},
  {"nf_right_segment", {0xe0b2}, ""}, {"nf_right_segment_thin", {0xe0b3}, ""}, {"nf_git", {0xf1d3}, ""},
  {"nf_git_branch", {0xe709, 0xe0a0}, ""}, {"nf_folder1", {0xf07c}, ""}, {"nf_folder2", {0xf115}, ""},
  {"nf_house1", {0xf015}, ""}, {"nf_house2", {0xf7db}, ""}, {"identical_to", {0x2261}, "hamburger"},
  {"not_identical_to", {0x2262}, "branch_untracked"}, {"strictly_equivalent_to", {0x2263}, "branch_identical"},
  {"upwards_arrow", {0x2191}, "branch_ahead"}, {"downwards_arrow", {0x2193}, "branch_behind"},
  {"up_down_arrow", {0x2195}, "branch_ahead_behind"}, {"black_right_pointing_triangle", {0x25b6}, "prompt"},
  {"vector_or_cross_product", {0x2a2f}, "failed"}, {"high_voltage_sign", {0x26a1}, "elevated"},
  {"sun", {0x2600, 0xfe0f}, "sunny sunrise"}, {"moon", {0x1f31b}, ""}, {"cloudy", {0x2601, 0xfe0f}, "cloud clouds"},
  {"rainy", {0x1f326, 0xfe0f}, "rain"}, {"foggy", {0x1f32b, 0xfe0f}, "fog"}, {"mist", {0x2591}, "haze"},
  {"snowy", {0x2744, 0xfe0f}, "snow"}, {"thunderstorm", {0x1f329, 0xfe0f}, "thunder"}, {"bel", {7}, ""},
  {"backspace", {8}, ""}, {"file_separator", {0x1c}, "file_sep fs"}, {"group_separator", {0x1d}, "group_sep gs"},
  {"record_separator", {0x1e}, "record_sep rs"}, {"unit_separator", {0x1f}, "unit_sep us"}}
local CHARBY
def("char", {ins="none", pos={"any"}, rest="any", flags={list={short="l"}, unicode={short="u"}, integer={short="i"}}, out="value"}, function(S, inp, a, f)
  if f.list then
    local o = list()
    for _, c in ipairs(CHARS) do
      local r = rec()
      local hx, al = {}, list()
      for i, cp in ipairs(c[2]) do
        hx[i] = ("%x"):format(cp)
      end
      for w in c[3]:gmatch("%S+") do
        al[#al + 1] = w
      end
      rset(r, "name", c[1])
      rset(r, "character", c[2][1] < 32 and "" or utf8.char(table.unpack(c[2])))
      rset(r, "unicode", concat(hx, " "))
      rset(r, "aliases", al)
      o[#o + 1] = r
    end
    return o
  end
  if #a == 0 then
    fail("nu::shell::missing_parameter", "Missing parameter: missing name of the character.", "missing name of the character")
  end
  local function bad(label)
    fail("nu::shell::type_mismatch", "Type mismatch.", label)
  end
  if f.integer or f.unicode then
    local o = {}
    for i, x in ipairs(a) do
      local cp
      if f.integer then
        if mtype(x) ~= "integer" then
          noconv(x, "int")
        end
        cp = x
        if cp < 0 or cp > 0x10FFFF or (cp >= 0xD800 and cp <= 0xDFFF) then
          bad("not a valid Unicode codepoint")
        end
      else
        if type(x) ~= "string" then
          noconv(x, "string")
        end
        cp = x:match("^%x+$") and #x <= 8 and tonumber(x, 16)
        if not cp or cp > 0x10FFFF or (cp >= 0xD800 and cp <= 0xDFFF) then
          bad("error decoding Unicode character")
        end
      end
      o[i] = utf8.char(cp)
    end
    return concat(o)
  end
  if not CHARBY then
    CHARBY = {}
    for _, c in ipairs(CHARS) do
      local v = utf8.char(table.unpack(c[2]))
      CHARBY[c[1]] = v
      for w in c[3]:gmatch("%S+") do
        CHARBY[w] = v
      end
    end
  end
  local v = type(a[1]) == "string" and CHARBY[a[1]]
  if not v then
    bad("error finding named character")
  end
  return v
end)
def("encode utf8", {ins="value", out="value"}, function(S, inp)
  local s = val(inp)
  if type(s) ~= "string" then
    badinput(s, "string")
  end
  return N.bin(s)
end)
local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function bytesof(v, who)
  v = val(v)
  if type(v) == "table" and v.t == "bin" then
    return v.s
  end
  if type(v) ~= "string" then
    throw(who..": expected a string or binary, got "..N.typeof(v))
  end
  return v
end
def("encode base64", {ins="value", out="value"}, function(S, inp)
  local s = bytesof(inp, "encode base64")
  return (s:gsub("..?.?", function(c)
    local b1, b2, b3 = c:byte(1, 3)
    local n = b1 * 65536 + (b2 or 0) * 256 + (b3 or 0)
    local o = {}
    for k = 3, 0, -1 do
      o[#o + 1] = B64:sub((n >> (6 * k)) % 64 + 1, (n >> (6 * k)) % 64 + 1)
    end
    if not b2 then
      o[3], o[4] = "=", "="
    elseif not b3 then
      o[4] = "="
    end
    return table.concat(o)
  end))
end)
-- strict, as nu's (the data_encoding crate): blocks of four characters, padding only at the end of a block (none
-- with --nopad, the last block then two or three characters), no whitespace, the bits past the last byte zero
def("decode base64", {ins="value", flags={url={}, nopad={}}, out="value"}, function(S, inp, a, f)
  local s = bytesof(inp, "decode base64")
  local function bad(why)
    fail("nu::shell::incorrect_value", "Incorrect value.", why)
  end
  local alpha = f.url and B64:sub(1, 62).."-_" or B64
  local o, i, n = {}, 1, #s
  if f.nopad and n % 4 == 1 then
    bad("invalid length at "..(n - 1))
  end
  if not f.nopad and n % 4 ~= 0 then
    bad("invalid length at "..(n - n % 4))
  end
  while i <= n do
    local blk = s:sub(i, i + 3)
    local data = blk:match("^([^=]*)=*$")
    if not data or #data < 2 or (#blk < 4 and #blk ~= #data) or (not f.nopad and #blk ~= 4) or (f.nopad and #data ~= #blk) then
      bad("invalid padding at "..(i - 1))
    end
    local bits = 0
    for k = 1, #data do
      local d = alpha:find(data:sub(k, k), 1, true)
      if not d then
        bad("invalid symbol at "..(i + k - 2))
      end
      bits = (bits << 6) | (d - 1)
    end
    local nbytes = #data * 6 // 8
    local extra = #data * 6 - nbytes * 8
    if bits & ((1 << extra) - 1) ~= 0 then
      bad("trailing bits at "..(i + #data - 2))
    end
    bits = bits >> extra
    for k = nbytes - 1, 0, -1 do
      o[#o + 1] = string.char((bits >> (8 * k)) & 255)
    end
    i = i + 4
  end
  return N.bin(table.concat(o))
end)
def("decode", {ins="value", pos={"any"}, out="value"}, function(S, inp, a)
  local enc = a[1] and N.to_str(a[1]):lower() or "utf-8"
  if enc ~= "utf-8" and enc ~= "utf8" then
    throw("unsupported: decode "..enc)
  end
  return N.utf8lossy(bytesof(inp, "decode"))
end)
def("hash sha256", {ins="value", flags={binary={short="b"}}, out="value"}, function(S, inp, a, f)
  local h = vp.sha256(bytesof(inp, "hash sha256"))
  if f.binary then
    return N.bin((h:gsub("%x%x", function(x)
      return string.char(tonumber(x, 16))
    end)))
  end
  return h
end)

return C
