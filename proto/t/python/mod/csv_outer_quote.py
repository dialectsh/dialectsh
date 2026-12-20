# SPDX-License-Identifier: MIT
import csv
d = csv.Sniffer().sniff("'a|b'", delimiters="|,")
print(d.delimiter, d.quotechar, d.doublequote)
