-- SPDX-License-Identifier: MIT
-- Originally written by Jan Kotek for Appubox.
-- argv[0] zforce: the core's zforce script (gzipzs.lua), run by sh as on Debian
return require("gzipcli").zscript("zforce", arg and arg[0], ...)
