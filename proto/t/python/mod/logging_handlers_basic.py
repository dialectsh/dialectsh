# SPDX-License-Identifier: MIT
import tempfile, logging, os
from logging.handlers import RotatingFileHandler, TimedRotatingFileHandler
with tempfile.TemporaryDirectory() as d:
    p=os.path.join(d,'log')
    h=RotatingFileHandler(p,maxBytes=7,backupCount=1)
    logging.basicConfig(handlers=[h],force=True,format="%(message)s")
    logging.warning("abc")
    logging.warning("def")
    h.close()
    for path in [p,p+'.1']:
        with open(path) as f: print(f.read().strip())
    t=TimedRotatingFileHandler(p,when="s",interval=5,delay=True)
    print(t.interval,t.when,t.stream)
    t.close()
