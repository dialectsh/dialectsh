-- SPDX-License-Identifier: MIT
-- pure/units.lua: unit tables shared by compilers and the value library. MIT
local UNITS = {ns=1, us=1000, ms=1000000, sec=1000000000, min=60000000000, hr=3600000000000, day=86400000000000, wk=604800000000000}
local SIZES = {b=1, kb=1000, mb=1000^2, gb=1000^3, tb=1000^4, pb=1000^5, eb=1000^6,
  kib=1024, mib=1024^2, gib=1024^3, tib=1024^4, pib=1024^5, eib=1024^6}
return {UNITS=UNITS, SIZES=SIZES}
