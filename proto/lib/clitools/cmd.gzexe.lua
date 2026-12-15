-- SPDX-License-Identifier: MIT
-- Originally written by Jan Kotek for Appubox.
-- argv[0] gzexe: the core's gzexe script (gzipzs.lua), run by sh as on Debian
return require("gzipcli").zscript("gzexe", arg and arg[0], ...)
