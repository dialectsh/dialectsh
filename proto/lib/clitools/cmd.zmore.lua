-- SPDX-License-Identifier: MIT
-- Originally written by Jan Kotek for Appubox.
-- argv[0] zmore: the core's zmore script (gzipzs.lua), run by sh as on Debian
return require("gzipcli").zscript("zmore", arg and arg[0], ...)
