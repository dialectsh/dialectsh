-- SPDX-License-Identifier: MIT
-- Originally written by Jan Kotek for Appubox.
-- argv[0] znew: the core's znew script (gzipzs.lua), run by sh as on Debian
return require("gzipcli").zscript("znew", arg and arg[0], ...)
