-- SPDX-License-Identifier: MIT
-- dialectsh-jq: the jq command under dialectsh's own name (spec/00-naming.md); the same code as lib/cmd/jq.lua. MIT
return assert(vp.libload((DSH_LIB or ".").."/cmd/jq.lua",_ENV))(...)
