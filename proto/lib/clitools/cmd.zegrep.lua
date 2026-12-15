-- SPDX-License-Identifier: MIT
-- Originally written by Jan Kotek for Appubox.
-- argv[0] zegrep: the core's zegrep script (gzipzs.lua), run by sh as on Debian
return require("gzipcli").zscript("zegrep", arg and arg[0], ...)
