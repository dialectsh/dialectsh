-- SPDX-License-Identifier: MIT
-- identity frontend: one unit, the program itself. MIT
return {program=true, units=function(src) local done return function() if done then return nil end done=true return "return function(...)\n"..src.."\nend" end end}
