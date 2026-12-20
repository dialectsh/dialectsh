# SPDX-License-Identifier: MIT
import getopt, os
os.environ["POSIXLY_CORRECT"] = ""
print(getopt.gnu_getopt(["file","-v"], "v"))
