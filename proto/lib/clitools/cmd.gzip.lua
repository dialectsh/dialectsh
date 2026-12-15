-- SPDX-License-Identifier: MIT
-- Originally written by Jan Kotek for Appubox.
-- argv[0] gzip: GNU gzip compatible front end (gzipcli.lua)
return require("gzipcli").main("gzip", arg and arg[0], ...)
