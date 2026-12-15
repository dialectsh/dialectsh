-- SPDX-License-Identifier: MIT
-- Originally written by Jan Kotek for Appubox.
-- argv[0] gunzip: GNU gzip compatible front end (gzipcli.lua)
return require("gzipcli").main("gunzip", arg and arg[0], ...)
