# SPDX-License-Identifier: MIT
import csv
print(csv.Sniffer().has_header("first,second\n3,2j\n1.5,2\n4j,5.5"))
