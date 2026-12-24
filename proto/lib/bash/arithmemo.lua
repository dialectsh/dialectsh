-- SPDX-License-Identifier: MIT
-- bash/arithmemo.lua: $(( that turns out to be no arithmetic, as in $((echo a) ), is read again as $( ( ) ). With one
-- inside another, each would be read twice for each level around it. So the places where that happened are kept, and
-- the commands that were read there.
-- read(close): the parser's reader of arithmetic, from P.i on; nil: none, P.i where it was
-- -> such a reader; list(sub_list) reads the commands after "$(", or gives those it read there
return function(P, read)
  local text, failed = nil, {}
  local function arith(close)
    if close ~= "))" then return read(close) end
    local start = P.i
    if P.src == text and failed[start] then return nil end
    local parts = read(close)
    if not parts then
      if P.src ~= text then text, failed = P.src, {} end
      failed[start] = {}
    end
    return parts
  end
  local function list(sub_list)
    local kept = P.src == text and failed[P.i + 1]
    if kept and kept.body then
      P.i, P.line = kept.stop, kept.line
      return kept.body
    end
    local here, warned = #P.here, P.warn and #P.warn or 0
    local body = sub_list()
    -- (what else reading them did would have to be done again: a here-document to come, a warning, an alias put in)
    if kept and P.src == text and #P.here == here and (P.warn and #P.warn or 0) == warned then
      kept.body, kept.stop, kept.line = body, P.i, P.line
    end
    return body
  end
  return arith, list
end
