-- SPDX-License-Identifier: MIT
-- Originally written by Jan Kotek for Appubox.
-- argv[0] zless: the core's zless script (gzipzs.lua), run by sh as on Debian
return require("gzipcli").zscript("zless", arg and arg[0], ...)
