# SPDX-License-Identifier: MIT
import getopt
for f in getopt.getopt, getopt.gnu_getopt:
    print(f(['-abc','x','--out=1','--','-z'],'ab:', ['output=']))
try:
    getopt.getopt(['-q'],'x')
except getopt.GetoptError as e:
    print(e.opt, e)
