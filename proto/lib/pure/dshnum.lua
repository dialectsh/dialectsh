-- SPDX-License-Identifier: MIT
-- dshnum.lua: what core/vp.c loads for a Rational ("dshnum.Rational") that crosses to a state where the dialectsh
-- runtime is not loaded yet. Loading lib/rt/dsh.lua registers the type with lib/rt/dshcore.lua's box there, whose
-- __xintern gives that state's own interned box for the copy. MIT
R.need("dsh")
return {}
