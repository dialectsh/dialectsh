-- SPDX-License-Identifier: MIT
-- Tokenization and string decoding for the Python parser.
local syntax = require("diagnostics").syntax
local mixed_indentation = "inconsistent use of tabs and spaces in indentation"
local missing_brace = "expected '}' in f-string"
local non_ascii_bytes = "bytes can only contain ASCII literal characters"
local M = {}
local Cursor = {}
Cursor.__index = Cursor

local function new_cursor(source, line, col)
  return setmetatable({source = source, pos = 1, line = line or 1, col = col or 1}, Cursor)
end

function Cursor:at(size)
  return self.source:sub(self.pos, self.pos + (size or 1) - 1)
end

function Cursor:advance(size)
  size = size or 1
  if size == 1 then
    if self:at() == "\n" then
      self.pos = self.pos + 1
      self.line = self.line + 1
      self.col = 1
    else
      self:advance_no_newline(1)
    end
    return
  end
  local last = self.pos + size - 1
  local newline = self.source:find("\n", self.pos, true)
  while newline and newline <= last do
    self.line = self.line + 1
    self.col = 1
    size = last - newline
    newline = self.source:find("\n", newline + 1, true)
  end
  self.pos = last + 1
  self.col = self.col + size
end

function Cursor:advance_no_newline(size)
  self.pos = self.pos + size
  self.col = self.col + size
end

function Cursor:fail(message)
  syntax(self.line, self.col, message)
end

function Cursor:comment()
  local finish = self.source:find("\n", self.pos, true) or #self.source + 1
  self:advance_no_newline(finish - self.pos)
end

function Cursor:continuation()
  if self:at(2) ~= "\\\n" then
    self:fail("expected a newline after the line continuation character")
  end
  if self.pos + 2 > #self.source then
    syntax(self.line, self.col, "unexpected end of input after line continuation", true)
  end
  self:advance(2)
end

local whitespace = {[" "] = true, ["\t"] = true, ["\f"] = true}
local quote = {["'"] = true, ['"'] = true}
local prefixes = {
  [""] = {}, u = {}, r = {raw=true},
  b = {bytes=true}, br = {bytes=true, raw=true},
  f = {fstring=true}, fr = {fstring=true, raw=true},
}
prefixes.rb = prefixes.br
prefixes.rf = prefixes.fr

local function string_prefix(cursor, spelling)
  if quote[cursor:at()] then return prefixes[spelling:lower()] end
end

local operators = {
  ["**="] = true, ["//="] = true, ["<<="] = true, [">>="] = true, ["..."] = true,
  ["=="] = true, ["!="] = true, ["<>"] = true, ["<="] = true, [">="] = true, [":="] = true, ["->"] = true,
  ["**"] = true, ["//"] = true, ["<<"] = true, [">>"] = true,
  ["+="] = true, ["-="] = true, ["*="] = true, ["/="] = true, ["%="] = true, ["@="] = true,
  ["&="] = true, ["|="] = true, ["^="] = true,
}
local opening = {["("] = ")", ["["] = "]", ["{"] = "}"}
local closing = {[")"] = true, ["]"] = true, ["}"] = true}
local max_nesting = 200

local function operator(cursor)
  local three, two = cursor:at(3), cursor:at(2)
  if operators[three] then
    return three
  end
  if operators[two] then
    return two
  end
  return cursor:at()
end

local function bracket(cursor, stack, op)
  if opening[op] then
    if #stack >= max_nesting then
      cursor:fail("too many nested delimiters")
    end
    stack[#stack + 1] = {close = opening[op], open = op, line = cursor.line, col = cursor.col}
  elseif closing[op] then
    local last = stack[#stack]
    if not last then
      cursor:fail("unmatched '" .. op .. "'")
    end
    if last.close ~= op then
      cursor:fail("expected '" .. last.close .. "' before '" .. op .. "'")
    end
    stack[#stack] = nil
  end
end

local digits = {x = "[0-9A-Fa-f]", o = "[0-7]", b = "[01]"}
local word_after_number = {["and"] = true, ["else"] = true, ["for"] = true, ["if"] = true,
  ["in"] = true, ["is"] = true, ["not"] = true, ["or"] = true}

local function digit_run(cursor, digit)
  if not cursor:at():match(digit) then
    cursor:fail("expected a digit in numeric literal")
  end
  repeat
    cursor:advance_no_newline(1)
    if cursor:at() == "_" then
      cursor:advance_no_newline(1)
      if not cursor:at():match(digit) then
        cursor:fail("expected a digit after '_' in numeric literal")
      end
    end
  until not cursor:at():match(digit)
end

local function decimal(cursor)
  local start = cursor.pos
  local floating = false
  if cursor:at() ~= "." then
    digit_run(cursor, "[0-9]")
  end
  if cursor:at() == "." then
    floating = true
    cursor:advance_no_newline(1)
    if cursor:at():match("[0-9]") then
      digit_run(cursor, "[0-9]")
    end
  end
  if cursor:at():match("[Ee]") and cursor:at(4):lower() ~= "else" then
    floating = true
    cursor:advance_no_newline(1)
    if cursor:at():match("[+%-]") then
      cursor:advance_no_newline(1)
    end
    digit_run(cursor, "[0-9]")
  end
  if cursor:at():match("[Jj]") then
    cursor:advance_no_newline(1)
    return
  end
  if not floating and cursor.source:sub(start, start) == "0" and cursor.source:sub(start, cursor.pos - 1):find("[1-9]") then
    syntax(cursor.line, cursor.col - (cursor.pos - start), "leading zeros in decimal integer literal")
  end
end

local function number(cursor)
  local base = cursor:at(2):match("^0([XxOoBb])$")
  if base then
    cursor:advance_no_newline(2)
    if cursor:at() == "_" then
      cursor:advance_no_newline(1)
    end
    digit_run(cursor, digits[base:lower()])
  else
    decimal(cursor)
  end
  if cursor:at():match("[A-Za-z_0-9]") then
    local word = cursor.source:match("^[A-Za-z_][A-Za-z_0-9]*", cursor.pos)
    if not word_after_number[word] then
      cursor:fail("invalid numeric literal")
    end
  end
end

local function name(cursor)
  local identifier = cursor.source:match("^[A-Za-z_\128-\255][A-Za-z_0-9\128-\255]*", cursor.pos)
  cursor:advance_no_newline(#identifier)
  return identifier
end

local simple_escape = {
  a = "\a", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t", v = "\v",
  ["\\"] = "\\", ["'"] = "'", ['"'] = '"', ["\n"] = "",
}
local hex_escape = {x = 2, u = 4, U = 8}

local function escape(cursor, context)
  local line, col = cursor.line, cursor.col
  cursor:advance_no_newline(1)
  local char = cursor:at()
  if char == "" or (context.fstring and (char == "{" or char == "}")) then
    return "\\"
  end
  if context.bytes and char:byte() >= 128 then
    cursor:fail(non_ascii_bytes)
  end
  cursor:advance(1)
  if context.raw or (context.bytes and (char == "u" or char == "U" or char == "N")) then
    return "\\" .. char
  end
  if simple_escape[char] ~= nil then
    return simple_escape[char]
  end
  if hex_escape[char] then
    local size = hex_escape[char]
    local hex = cursor:at(size)
    if #hex ~= size or hex:find("[^0-9A-Fa-f]") then
      syntax(line, col, "truncated \\" .. char .. " escape")
    end
    local codepoint = tonumber(hex, 16)
    if codepoint > 0x10ffff then
      syntax(line, col, "Unicode escape out of range")
    end
    cursor:advance_no_newline(size)
    if context.bytes then return string.char(codepoint) end
    return utf8.char(codepoint)
  end
  if char:match("[0-7]") then
    local tail = cursor:at(2):match("^[0-7]*")
    cursor:advance_no_newline(#tail)
    local value = tonumber(char .. tail, 8)
    if context.bytes then return string.char(value & 255) end
    return utf8.char(value)
  end
  if char == "N" then
    local label = cursor.source:match("^{([A-Za-z0-9 %-]+)}", cursor.pos)
    if not label then syntax(line, col, "malformed named Unicode escape") end
    local code = require("unicode_escape")(require("unicode_names")).lookup(label)
    if not code then syntax(line, col, "unknown or unsupported Unicode character name") end
    cursor:advance_no_newline(#label + 2)
    return utf8.char(code)
  end
  return "\\" .. char
end

-- Tokenization validates boundaries without capturing pieces. Decoding
-- rescans with capture=true. Raw fields use one-based byte offsets with
-- an exclusive end so the caller can recover the source text.
local string_literal
local replacement

local function literal_parts(cursor, context, depth, is_format, capture)
  local pieces = capture and {}
  local literal = capture and {}
  -- Bytes from start up to the cursor have yet to be copied.
  local start = cursor.pos

  local function append_literal_span(value)
    if literal then
      literal[#literal + 1] = cursor.source:sub(start, cursor.pos - 1)
      if value then
        literal[#literal + 1] = value
      end
    end
  end

  local function flush()
    if literal then
      append_literal_span()
      local value = table.concat(literal)
      if value ~= "" then
        pieces[#pieces + 1] = {value = value}
      end
      literal = {}
    end
  end

  local function scan_brace(char)
    if not is_format and cursor:at(2) == char .. char then
      append_literal_span(char)
      cursor:advance_no_newline(2)
    elseif char == "{" then
      flush()
      local field = replacement(cursor, context, depth + 1, capture)
      if pieces then
        pieces[#pieces + 1] = field
      end
    else
      cursor:fail("single '}' is not allowed in an f-string")
    end
  end

  while true do
    local char = cursor:at()
    local ends_string = cursor:at(#context.delimiter) == context.delimiter
    if char == "" or (char == "\n" and #context.delimiter == 1) or (ends_string and is_format) then
      local message = "unterminated string literal"
      if is_format then
        message = "unterminated f-string format specifier"
      end
      syntax(context.line, context.col, message, char == "")
    end
    if ends_string or (is_format and char == "}") then
      flush()
      return pieces
    end
    if char == "\\" then
      append_literal_span()
      local value = escape(cursor, context)
      if literal then
        literal[#literal + 1] = value
      end
      start = cursor.pos
    elseif context.fstring and (char == "{" or char == "}") then
      scan_brace(char)
      start = cursor.pos
    elseif char == "\n" then
      cursor:advance()
    elseif context.bytes and char:byte() >= 128 then
      cursor:fail(non_ascii_bytes)
    else
      cursor:advance_no_newline(1)
    end
  end
end

function string_literal(cursor, prefix, line, col, depth, capture)
  local delimiter = cursor:at()
  if cursor:at(3) == delimiter:rep(3) then
    delimiter = delimiter:rep(3)
  end
  cursor:advance_no_newline(#delimiter)
  local context = {delimiter = delimiter, line = line, col = col, outer_depth = depth,
    bytes = prefix.bytes, raw = prefix.raw, fstring = prefix.fstring or false}
  local pieces = literal_parts(cursor, context, depth, false, capture)
  cursor:advance_no_newline(#delimiter)
  return pieces, context.fstring
end

local function field_comment(cursor, comments)
  local start = cursor.pos
  cursor:comment()
  if comments then
    comments[#comments + 1] = {start, cursor.pos}
  end
end

local function field_space(cursor, comments)
  while true do
    local char = cursor:at()
    if whitespace[char] then
      cursor:advance_no_newline(1)
    elseif char == "\n" then
      cursor:advance()
    elseif char == "#" then
      field_comment(cursor, comments)
    elseif char == "\\" then
      cursor:continuation()
    else
      return
    end
  end
end

local function field_expression(cursor, depth, comments)
  local stack = {}
  while true do
    local char = cursor:at()
    local line, col = cursor.line, cursor.col
    if char == "" then
      cursor:fail(missing_brace)
    elseif char == "#" then
      field_comment(cursor, comments)
    elseif char == "\\" then
      cursor:continuation()
    elseif quote[char] then
      string_literal(cursor, prefixes[""], line, col, depth)
    elseif char:match("[A-Za-z_]") or char:byte() >= 128 then
      local prefix = string_prefix(cursor, name(cursor))
      if prefix then
        string_literal(cursor, prefix, line, col, depth)
      end
    elseif char == "\n" then
      cursor:advance()
    else
      local op = operator(cursor)
      if #stack == 0 and (char == "}" or char == ":" or op == "=" or op == "!") then
        return char
      end
      bracket(cursor, stack, op)
      cursor:advance_no_newline(#op)
    end
  end
end

local function debug_prefix(source, start, finish, comments)
  local parts = {}
  for _, comment in ipairs(comments) do
    parts[#parts + 1] = source:sub(start, comment[1] - 1)
    start = comment[2]
  end
  parts[#parts + 1] = source:sub(start, finish - 1)
  return table.concat(parts)
end

local max_relative_field_depth = 3
function replacement(cursor, context, depth, capture)
  if depth - context.outer_depth > max_relative_field_depth then
    cursor:fail("f-string: expressions nested too deeply")
  end
  if depth > max_nesting then
    cursor:fail("too many nested f-string fields")
  end
  local opening_pos = cursor.pos
  cursor:advance_no_newline(1)
  local start, line, col = cursor.pos, cursor.line, cursor.col
  local comments = capture and {}
  local char = field_expression(cursor, depth, comments)
  local finish = cursor.pos
  local debug
  if char == "=" then
    cursor:advance_no_newline(1)
    field_space(cursor, comments)
    if capture then
      debug = debug_prefix(cursor.source, start, cursor.pos, comments)
    end
    char = cursor:at()
  end
  local conversion
  if char == "!" then
    cursor:advance_no_newline(1)
    conversion = cursor:at()
    if conversion ~= "s" and conversion ~= "r" and conversion ~= "a" then
      cursor:fail("expected 's', 'r', or 'a' after '!' in f-string")
    end
    cursor:advance_no_newline(1)
    field_space(cursor)
    char = cursor:at()
  end
  local format
  if char == ":" then
    cursor:advance_no_newline(1)
    format = literal_parts(cursor, context, depth, true, capture)
  end
  if cursor:at() ~= "}" then
    cursor:fail(missing_brace)
  end
  cursor:advance_no_newline(1)
  if capture then
    return {expr = cursor.source:sub(start, finish - 1), format = format, conversion = conversion,
      debug = debug, line = line, col = col, start = opening_pos, finish = cursor.pos}
  end
end

local function string_parts(raw, line, col)
  local cursor = new_cursor(raw, line, col)
  local spelling = raw:match("^[A-Za-z]*")
  cursor:advance_no_newline(#spelling)
  local prefix = string_prefix(cursor, spelling)
  if not prefix then
    cursor:fail("expected a string literal")
  end
  local pieces, is_fstring = string_literal(cursor, prefix, cursor.line, col or 1, 0, true)
  if cursor:at() ~= "" then
    cursor:fail("unexpected text after string literal")
  end
  return pieces, is_fstring
end

function M.decode(raw, line, col)
  local pieces, is_fstring = string_parts(raw, line, col)
  local text = {}
  for _, piece in ipairs(pieces) do
    text[#text + 1] = piece.value or raw:sub(piece.start, piece.finish - 1)
  end
  return table.concat(text), is_fstring
end

function M.fstring(raw, line, col)
  local pieces, is_fstring = string_parts(raw, line, col)
  if not is_fstring then
    syntax(line or 1, col or 1, "expected an f-string")
  end
  return pieces
end

local function emit(tokens, kind, value, line, col)
  tokens[#tokens + 1] = {kind = kind, value = value, line = line, col = col}
end

-- Tabs reach the next eight-column stop in col but count as one in alt.
-- Different nesting under the two measures reveals ambiguous indentation.
local tab_width = 8
-- Includes the initial zero-indent entry.
local max_indent_levels = 100

local function scan_indent(cursor)
  local col, alt, continuation = 0, 0, nil
  local start = cursor.pos
  while true do
    local char = cursor:at()
    if char == " " then
      col, alt = col + 1, alt + 1
    elseif char == "\t" then
      col, alt = (col // tab_width + 1) * tab_width, alt + 1
    elseif char == "\f" then
      col, alt = 0, 0
    elseif char == "\\" then
      if not continuation and col ~= 0 then
        continuation = col
      end
      cursor:continuation()
      start = cursor.pos
      goto next_char
    else
      break
    end
    cursor:advance_no_newline(1)
    ::next_char::
  end
  -- A continuation fixes both measures at the first nonzero column.
  -- Only whitespace on the final physical line belongs to the token span.
  return start, continuation or col, continuation or alt
end

local function indentation(cursor, stack, tokens, in_brackets)
  local start, col, alt = scan_indent(cursor)
  local char = cursor:at()
  if in_brackets or char == "" or char == "#" or char == "\n" then
    return
  end
  local last = stack[#stack]
  if col > last.col then
    if #stack >= max_indent_levels then
      cursor:fail("too many levels of indentation")
    end
    if alt <= last.alt then
      cursor:fail(mixed_indentation)
    end
    stack[#stack + 1] = {col = col, alt = alt}
    emit(tokens, "INDENT", cursor.source:sub(start, cursor.pos - 1), cursor.line, cursor.col)
    return
  end
  while col < last.col do
    stack[#stack] = nil
    emit(tokens, "DEDENT", "", cursor.line, cursor.col)
    last = stack[#stack]
  end
  if col ~= last.col then
    cursor:fail("unindent does not match an outer indentation level")
  elseif alt ~= last.alt then
    cursor:fail(mixed_indentation)
  end
end

local function scan_token(cursor, brackets, tokens)
  local pos, line, col = cursor.pos, cursor.line, cursor.col
  local char = cursor:at()
  local kind, prefix
  if quote[char] then
    prefix = prefixes[""]
  elseif char:match("[A-Za-z_]") or char:byte() >= 128 then
    local identifier = name(cursor)
    prefix = string_prefix(cursor, identifier)
    if not prefix then
      kind = "NAME"
      if identifier:find("[\128-\255]") then
        local normalized, bad, code = require("identifier").normalize(identifier)
        if not normalized then
          syntax(line, col + bad - 1, string.format("invalid identifier character U+%04X", code))
        end
        -- Keyword recognition uses the spelling in the source. Normalization
        -- applies to the actual name in the AST, never to keyword tokens.
        emit(tokens, kind, identifier, line, col)
        tokens[#tokens].normalized = normalized
        return
      end
    end
  elseif char:match("[0-9]") or (char == "." and cursor:at(2):match("^%.[0-9]$")) then
    kind = "NUMBER"
    number(cursor)
  elseif char:match("[(){}%[%],:;.=+*/%%@&|%^~<>!%-]") then
    local op = operator(cursor)
    if op == "!" then
      cursor:fail("expected '=' after '!'")
    end
    kind = "OP"
    bracket(cursor, brackets, op)
    cursor:advance_no_newline(#op)
  else
    cursor:fail("invalid character " .. ("%q"):format(char))
  end
  if prefix then
    kind = "STRING"
    string_literal(cursor, prefix, line, col, 0)
  end
  emit(tokens, kind, cursor.source:sub(pos, cursor.pos - 1), line, col)
  if prefix then
    local token = tokens[#tokens]
    token.bytes = prefix.bytes or false
    token.fstring = prefix.fstring or false
  end
end

local function source_cursor(source)
  source = source:gsub("\r\n", "\n"):gsub("\r", "\n")
  if source:sub(1, 3) == "\239\187\191" then
    source = source:sub(4)
  end
  local cursor = new_cursor(source)
  local _, bad_byte = utf8.len(source)
  local null = source:find("\0", 1, true)
  if null and (not bad_byte or null < bad_byte) then
    cursor:advance(null - 1)
    cursor:fail("source contains a null byte")
  elseif bad_byte then
    cursor:advance(bad_byte - 1)
    cursor:fail("source is not valid UTF-8")
  end
  return cursor
end

function M.tokens(source, first_statement)
  local cursor = source_cursor(source)
  local tokens, brackets = {}, {}
  local indents = {{col = 0, alt = 0}}
  local beginning, has_code = true, false
  while cursor:at() ~= "" do
    if beginning then
      indentation(cursor, indents, tokens, #brackets > 0)
      beginning = false
    end
    local char = cursor:at()
    if whitespace[char] then
      cursor:advance_no_newline(1)
    elseif char == "#" then
      cursor:comment()
    elseif char == "\n" then
      if #brackets == 0 and has_code then
        emit(tokens, "NEWLINE", char, cursor.line, cursor.col)
        if first_statement then return tokens end
        has_code = false
      end
      cursor:advance()
      beginning = true
    elseif char == "\\" then
      cursor:continuation()
    elseif char ~= "" then
      scan_token(cursor, brackets, tokens)
      has_code = true
    end
  end
  local unclosed = brackets[#brackets]
  if unclosed then
    syntax(unclosed.line, unclosed.col, "unclosed '" .. unclosed.open .. "'", true)
  end
  if has_code then
    emit(tokens, "NEWLINE", "", cursor.line, cursor.col)
  end
  for _ = #indents, 2, -1 do
    emit(tokens, "DEDENT", "", cursor.line, cursor.col)
  end
  emit(tokens, "EOF", "", cursor.line, cursor.col)
  return tokens
end

return M
