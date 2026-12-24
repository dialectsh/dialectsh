-- SPDX-License-Identifier: MIT
-- Cut a document that comes in pieces after its last complete markup. Each piece is read once: what an unfinished
-- comment, section, instruction, tag or document type waits for is kept, and the pieces are joined when it is there.
local PLACES = "['\"%[%]<>]"

-- STATE says what the markup waits for: CLOSE, a text, and whether that is the END of the markup; else, in a tag or a
-- document type, the next quote, bracket or ">". Read S from POS on. The result is the place where the markup ends, or
-- nil, and then CARRY is what of S must be read again with the next piece.
local function read(state, s, pos)
  while true do
    local close = state.close
    if close then
      local _, last = s:find(close, pos, true)
      if not last then
        state.carry = s:sub(math.max(pos, #s - #close + 2))
        return
      end
      if state.ends then return last end
      state.close, pos = nil, last + 1
    end
    local at = s:find(PLACES, pos)
    if not at then
      state.carry = ""
      return
    end
    pos = at + 1
    local c = s:sub(at, at)
    if c == ">" and not state.bracket then return at end
    if c == "'" or c == '"' then state.close = c
    elseif c == "[" then state.bracket = true
    elseif c == "]" then state.bracket = false
    elseif c == "<" and state.bracket then
      local start = s:sub(at, at + 3)
      if start == "<!--" then state.close, pos = "-->", at + 2
      elseif start:sub(1, 2) == "<?" then state.close, pos = "?>", at + 1
      elseif ("<!--"):sub(1, #start) == start then
        state.carry = start
        return
      end
    end
  end
end

-- The state for the markup at the "<" at I and where to read on, or nil when its kind is not known yet.
local function begin(s, i)
  if s:sub(i, i + 3) == "<!--" then return {close = "-->", ends = true}, i + 4 end
  if s:sub(i, i + 8) == "<![CDATA[" then return {close = "]]>", ends = true}, i + 2 end
  if s:sub(i, i + 1) == "<?" then return {close = "?>", ends = true}, i + 2 end
  local start = s:sub(i, i + 8)
  if ("<!--"):sub(1, #start) == start or ("<![CDATA["):sub(1, #start) == start then return end
  return {bracket = false}, i + 1
end

local M = {}
M.__index = M
function M.new()
  return setmetatable({pieces = {}, size = 0, open = nil, short = false}, M)
end

function M:keep(text)
  self.pieces, self.size = {text}, #text
end

-- Add PIECE to what is there without reading it.
function M:hold(piece)
  self.pieces[#self.pieces + 1] = piece
  self.size = self.size + #piece
end

function M:text()
  return table.concat(self.pieces)
end

-- Add PIECE. The result is all of the text and where its last complete markup ends, or nil while one is unfinished.
function M:add(piece)
  local stop, open = 0, self.open
  if open then
    local last = read(open, open.carry .. piece, 1)
    if not last then
      self:hold(piece)
      return
    end
    stop = self.size + last - #open.carry
  end
  self:hold(piece)
  self.open, self.short = nil, false
  local s = self:text()
  while true do
    local i = s:find("<", stop + 1, true)
    if not i then return s, stop end
    local state, pos = begin(s, i)
    self.short = not state
    local last = state and read(state, s, pos)
    if not last then
      self.open = state
      return s, stop
    end
    stop = last
  end
end
return M
