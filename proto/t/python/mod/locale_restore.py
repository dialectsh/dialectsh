# SPDX-License-Identifier: MIT
import locale as loc

loc.setlocale(loc.LC_ALL, "C")
loc.setlocale(loc.LC_NUMERIC, "C.UTF-8")
saved = loc.setlocale(loc.LC_ALL)
loc.setlocale(loc.LC_ALL, "C")
loc.setlocale(loc.LC_ALL, saved)
print(loc.setlocale(loc.LC_NUMERIC), loc.setlocale(loc.LC_TIME))
try:
    loc.setlocale(loc.LC_ALL, saved.replace("LC_TIME=C", "LC_TIME=invalid"))
except loc.Error:
    print(loc.setlocale(loc.LC_ALL) == saved)
