-- SPDX-License-Identifier: MIT
-- bunzip2: bzip2 -d, from lib/cmd/bzip2.lua, which reads the name it is called by
local R,NAME=...
return assert(vp.libload((DSH_LIB or ".").."/cmd/bzip2.lua",_ENV))(R,NAME)
