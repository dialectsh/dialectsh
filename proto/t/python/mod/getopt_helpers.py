# SPDX-License-Identifier: MIT
import getopt
print(getopt.long_has_args("val", ["value="]), getopt.short_has_arg("x", "x:"))
print(getopt.do_shorts([], "x", "x:", ["item", "-y"]))
print(getopt.do_longs([], "val=3", ["value="], []))
print(str(getopt.GetoptError("bad", "x")))
