# SPDX-License-Identifier: MIT
import logging.config
h = logging.FileHandler("a.log")
logging.root.addHandler(h)
logging.config.dictConfig({"version":1,"root":{"handlers":[]}})
print(h.stream is None)
