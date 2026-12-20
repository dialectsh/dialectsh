# SPDX-License-Identifier: MIT
import csv, io
for kw in [dict(delimiter=';'), dict(quoting=csv.QUOTE_ALL), dict(quoting=True), dict(quotechar="'"),
           dict(doublequote=1), dict(skipinitialspace=0), dict(strict=0), dict(strict=None),
           dict(lineterminator='|'), dict(delimiter=''), dict(delimiter=';;'), dict(delimiter=1),
           dict(lineterminator=5), dict(quoting=9), dict(bogus=1)]:
    out = io.StringIO()
    try:
        csv.writer(out, **kw).writerow(['a b', 'c;d', "e'f", 'g"h', 'i|j', None, 3])
        print(kw, repr(out.getvalue()))
    except TypeError as e:
        print(kw, 'TypeError', e)
src = 'x;y, z\n1;2, "3"\n4\n5,6,7,8\n'
for kw in [dict(delimiter=';'), dict(skipinitialspace=1), dict(skipinitialspace=''), dict(skipinitialspace=[]),
           dict(skipinitialspace=None), dict(restval='-'), dict(restkey='rest'), dict(restkey=None),
           dict(quotechar="'"), dict(delimiter='')]:
    try:
        print(kw, [dict(r) for r in csv.DictReader(io.StringIO(src), **kw)])
    except TypeError as e:
        print(kw, 'TypeError', e)
print(list(csv.DictReader(io.StringIO("a,b\n'1,2',3\n"), quotechar="'")))
