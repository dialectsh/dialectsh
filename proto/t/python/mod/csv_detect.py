# SPDX-License-Identifier: MIT
import csv
for s in ['"","b,c"\n"","foo"\n', 'x+"b""b"\ny+"c"\n', "a, b c\nd, e\n"]:
    d = csv.Sniffer().sniff(s)
    print(d.delimiter, d.doublequote, d.skipinitialspace)
