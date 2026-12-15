-- SPDX-License-Identifier: MIT
-- Originally written by Jan Kotek for Appubox.
-- argv[0] zcmp: the core's zcmp script (gzipzs.lua), run by sh as on Debian
return require("gzipcli").zscript("zcmp", arg and arg[0], ...)
