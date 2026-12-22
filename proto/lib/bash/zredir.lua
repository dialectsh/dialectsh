-- SPDX-License-Identifier: MIT
-- Alternative zsh spellings of output redirections, longest match first.
local aliases = {
  [">!"] = ">|", [">>!"] = ">>|", [">>|"] = ">>|",
  [">&!"] = "&>|", [">&|"] = "&>|", ["&>!"] = "&>|", ["&>|"] = "&>|",
  [">>&"] = "&>>", [">>&!"] = "&>>|", [">>&|"] = "&>>|",
  ["&>>!"] = "&>>|", ["&>>|"] = "&>>|"
}
return function(P, source, line)
  for size = 4, 2, -1 do
    local spelling = source:sub(P.i, P.i + size - 1)
    local op = aliases[spelling]
    if op then
      P.i = P.i + #spelling
      return {t = "redir", op = op, line = line}
    end
  end
end
