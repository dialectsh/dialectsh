-- SPDX-License-Identifier: MIT
-- Originally written by Jan Kotek for Appubox.
-- argv[0] zdiff: the core's zdiff script (gzipzs.lua), run by sh as on Debian
return require("gzipcli").zscript("zdiff", arg and arg[0], ...)
