# SPDX-License-Identifier: MIT
import csv, io
for q in range(6):
    f=io.StringIO()
    csv.writer(f, quoting=q, escapechar='\\').writerow([1, 'a,b', None, '"'])
    print(repr(f.getvalue()), list(csv.reader(f.getvalue().splitlines(True), quoting=q, escapechar='\\')))
csv.register_dialect('test', delimiter=';')
print(csv.list_dialects(), list(csv.reader(['a;b'], 'test')))
print(csv.Sniffer().sniff('a;b\n1;2').delimiter)
try:
    list(csv.reader(['"a'], strict=[1]))
except csv.Error as e:
    print(e)
print(csv.Sniffer().has_header("first,second\n10,20\n30,40\n"))
print(list(csv.reader(['x|y\\|z'],delimiter='|',escapechar='\\',quotechar=None)))
