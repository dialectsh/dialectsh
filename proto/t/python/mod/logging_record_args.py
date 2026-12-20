# SPDX-License-Identifier: MIT
import logging
try:
    logging.LogRecord("name", 10)
except TypeError:
    print("missing")
r = logging.LogRecord("name", 10, None, 2, "hey", (), None)
print(r.filename, r.module)
