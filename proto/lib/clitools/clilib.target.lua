-- SPDX-License-Identifier: MIT
-- dialectsh adapter: use the shell's locale-aware display-cell count for clilib text.
return { name = 'dialectsh', width = function(s)
  local n = 0
  local q = require 'clilib.quote'
  for _, cp in utf8.codes(s) do n = n + math.max(0, q.width(cp)) end
  return n
end }
