-- SPDX-License-Identifier: MIT
-- rt/vcmds.lua: builtin commands as a table with metadata (name, input kind, argument shapes, flags). MIT
-- ins: "stream" (lazy items), "list" (materialised), "value" (one value; lists map over items), "any", "none".
-- "manual" forwards block input or calls N.input only when it uses that input.
-- Every invocation goes through N.call, which calls R.hook({kind="exec"}) like sh does.
local C = R.need("vcommon").C
R.need("vflow")
R.need("vslice")
R.need("vsort")
R.need("vrecords")
R.need("vmath")
R.need("vstrings")
R.need("vconvert")
R.need("vformats")
R.need("vfiles")
R.need("vdates")
R.need("vbytes")
R.need("vglob")
R.need("vdisplay")

for _, n in ipairs{
  "length", "reverse", "sort", "uniq", "drop", "skip", "any", "all", "window", "chunks", "flatten",
  "str join", "compact", "sort-by", "group-by", "skip while", "take while", "skip until", "take until", "uniq-by"
} do
  if C[n] then
    C[n].norange = true
  end
end
-- the nu built-ins that are classic tools: wrappers over the embedded utilities
R.need("vtools")
-- ls, ps and SQLite over the table sources
R.need("vsrc")
-- help and scope (nu help texts, the commands in scope)
R.need("vhelp")
return C
