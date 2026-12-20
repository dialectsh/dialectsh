# SPDX-License-Identifier: MIT
from sqlite3.__main__ import main
try:
    main([':memory:', 'select 3'])
except SystemExit as exc:
    print(exc.code)
