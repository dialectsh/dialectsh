# SPDX-License-Identifier: MIT
import logging
logging.raiseExceptions = False
logging.basicConfig(filename="e.log", filemode="w", format="%(message)s")
try:
    logging.warning("%d","oops")
    logging.warning("next")
except Exception as e: print(type(e).__name__)
print(repr(open("e.log").read()))
