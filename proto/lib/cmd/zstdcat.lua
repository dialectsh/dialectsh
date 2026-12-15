-- SPDX-License-Identifier: MIT
-- zstdcat: zstd -dcf, from lib/cmd/zstd.lua, which reads the name it is called by
local R,NAME=...
return assert(vp.libload((DSH_LIB or ".").."/cmd/zstd.lua",_ENV))(R,NAME)
