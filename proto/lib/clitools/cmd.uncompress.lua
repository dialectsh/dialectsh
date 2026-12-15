-- SPDX-License-Identifier: MIT
-- Originally written by Jan Kotek for Appubox.
-- argv[0] uncompress: as Debian, the same program as gunzip
return require("gzipcli").main("gunzip", arg and arg[0], ...)
