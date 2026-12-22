-- SPDX-License-Identifier: MIT
-- Select and splice an alias. Pending expansions are keyed by alias name and
-- store the size of the source tail, which survives edits before that tail.
return function(P, opts, src, t, mode, reserved, active, tail)
  if not opts.aliases or t.t ~= "word" or t.asg or not t.a then return end
  local aliases, global, suffix = opts.aliases()
  local name = t.v or P.zsh and t.raw
  if not aliases or not name or mode == "global" and not (global and global[name]) then return end
  if P.zsh and reserved[name] and opts.zoption and opts.zoption("posixaliases") then return end
  local text = aliases[name]
  if not text and P.zsh and suffix and not mode then
    -- The filename stays in the source as the first argument of the expansion.
    -- Keep its suffix active until that word has been read again, even if the
    -- handler ends with a command separator.
    local ext = name:match("^.+%.([^./]+)$")
    if ext and suffix[ext] then
      name = "\0" .. ext
      text = suffix[ext] .. " " .. t.raw
    end
  end
  if not text then return end
  for n, pos in pairs(active) do if tail < pos then active[n] = nil end end
  if active[name] then return end
  active[name] = tail
  local rest = src:sub(P.i)
  -- A trailing digit in an alias before a redirection is not its descriptor.
  local sep = rest:match("^[<>]") and not text:match("[ \t\n]$") and text ~= "" and " " or ""
  return src:sub(1, t.a - 1) .. text .. sep .. rest, text
end
