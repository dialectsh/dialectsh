-- SPDX-License-Identifier: MIT
-- Originally written by Jan Kotek for Appubox.
-- argv[0] zgrep: the core's zgrep script (gzipzs.lua), run by sh as on Debian
return require("gzipcli").zscript("zgrep", arg and arg[0], ...)
