# SPDX-License-Identifier: MIT
import logging.handlers, logging.config, io, fileinput
s = io.StringIO()
logging.basicConfig(stream=s, level=logging.WARNING)
try: logging.config.dictConfig({"version":1,"root":{"handlers":[]}}, 0)
except TypeError: pass
logging.warning("ok")
print(bool(s.getvalue()))
with fileinput.input("lines") as f:
    print(f.readline().strip())
    try: f.nextfile(0)
    except TypeError: pass
    print(f.readline().strip())
h = logging.handlers.RotatingFileHandler("rotate", backupCount=1)
h.stream.write("before")
try: h.doRollover(None)
except TypeError: pass
h.close()
print(bool(open("rotate").read()))
