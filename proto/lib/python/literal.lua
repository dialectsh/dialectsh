-- SPDX-License-Identifier: MIT
-- Exact mapping-pattern keys and complex literal conversion for the parser.

-- Each 28-bit word occupies seven hex digits. 37 words cover 1024 binary
-- exponent positions, leaving rounding to the hexadecimal conversion.
local word_bits = 28
local word_mask = (1 << word_bits) - 1
local decimal_chunk_digits = 9
local max_float_words = (1024 + word_bits - 1) // word_bits
local M = {max_decimal_digits=4300}
local widths = {[2]=1, [8]=3, [16]=4}

local function convert(text, base)
  local words = {}
  if base == 10 then
    -- Nine digits per chunk keep each multiply within 64 bits.
    for i = 1, #text, decimal_chunk_digits do
      local part = text:sub(i, i + decimal_chunk_digits - 1)
      local scale, carry = 1, tonumber(part)
      for _ = 1, #part do scale = scale * 10 end
      for j, v in ipairs(words) do
        local n = v * scale + carry
        words[j], carry = n & word_mask, n >> word_bits
      end
      while carry > 0 do
        words[#words + 1], carry = carry & word_mask, carry >> word_bits
      end
    end
  else
    -- Power-of-two spellings can be much larger, so pack them in one pass.
    local chunk, bits = 0, 0
    for i = #text, 1, -1 do
      chunk = chunk | (tonumber(text:sub(i, i), base) << bits)
      bits = bits + widths[base]
      if bits >= word_bits then
        words[#words + 1], chunk, bits = chunk & word_mask, chunk >> word_bits, bits - word_bits
      end
    end
    if bits > 0 then words[#words + 1] = chunk end
    while words[#words] == 0 do words[#words] = nil end
  end
  return words
end

-- A complex literal converts the real term to binary64. Use a single rounded
-- conversion from hexadecimal, even for binary and octal integer spellings.
function M.as_float(text, base)
  local words = convert(text, base)
  if #words > max_float_words then return math.huge end
  local hex = {}
  for i = #words, 1, -1 do hex[#hex + 1] = string.format("%07x", words[i]) end
  return tonumber("0x" .. table.concat(hex) .. "p0")
end

-- Table keys keep interned numbers distinct from string literals.
local function intern_key(pool, spelling)
  if not pool[spelling] then pool[spelling] = {} end
  return pool[spelling]
end

local function integer_key(key_pool, negative, text, base)
  local spelling = (negative and "-" or "+") .. table.concat(convert(text, base), ",")
  return intern_key(key_pool, spelling)
end

-- Use the same key equivalences as a Python dict, including True == 1.
-- Dotted keys are checked at runtime after evaluating their attributes.
local none_key = {}
function M.literal_key(key, key_pool)
  if key.kind == "Bytes" then return "b" .. key.value end
  if key.kind == "Complex" then
    if key.imag == 0 then
      local term = {kind="Constant", value=math.abs(key.real)}
      if key.real < 0 then term = {kind="UnaryOp", operand=term} end
      return M.literal_key(term, key_pool)
    end
    local name = string.format("j%a,%a", key.real == 0 and 0.0 or key.real, key.imag)
    return intern_key(key_pool, name)
  end
  local negative = key.kind == "UnaryOp"
  if negative then key = key.operand end
  if key.kind == "BigInt" then return integer_key(key_pool, negative, key.value, key.base) end
  if key.kind ~= "Constant" then return nil end
  if key.value == nil then return none_key end
  if type(key.value) == "string" then return "s" .. key.value end
  if type(key.value) == "boolean" then return key.value and 1 or 0 end
  if type(key.value) == "number" and key.value >= 0x1p63 and key.value < math.huge then
    return integer_key(key_pool, negative, string.format("%.0f", key.value), 10)
  end
  if negative then return -key.value end
  return key.value
end

return M
