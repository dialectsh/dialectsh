-- SPDX-License-Identifier: MIT
-- Originally written by Jan Kotek for Appubox.
-- argv[0] zcat: GNU gzip compatible front end (gzipcli.lua)
return require("gzipcli").main("zcat", arg and arg[0], ...)
