# SPDX-License-Identifier: MIT
import logging.handlers, glob
h = logging.handlers.TimedRotatingFileHandler("b.log", when="D", utc=True)
logging.root.addHandler(h)
logging.warning("one")
h.doRollover()
logging.warning("two")
h.doRollover()
h.close()
print(sorted(open(f).read().strip() for f in glob.glob("b.log*")))
