# SPDX-License-Identifier: MIT
import logging as log
child = log.getLogger("pkg.api")
parent = log.getLogger("pkg")
print(child.parent is parent, parent.manager.loggerDict["pkg.api"] is child)
log.addLevelName(23, "STATUS")
print(log.getLevelNamesMapping()["STATUS"])
h = log.StreamHandler()
h.name = "display"
print(log.getHandlerByName("display") is h)
h.name = "console"
print(sorted(log.getHandlerNames()))
h.close()
print(log.getHandlerByName("console"))
