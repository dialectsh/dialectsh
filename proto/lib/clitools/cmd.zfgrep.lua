-- SPDX-License-Identifier: MIT
-- Originally written by Jan Kotek for Appubox.
-- argv[0] zfgrep: the core's zfgrep script (gzipzs.lua), run by sh as on Debian
return require("gzipcli").zscript("zfgrep", arg and arg[0], ...)
