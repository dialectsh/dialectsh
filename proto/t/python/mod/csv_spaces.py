# SPDX-License-Identifier: MIT
import csv
import io

out = io.StringIO()
opts = dict(delimiter=" ", skipinitialspace=True)
csv.writer(out, **opts).writerow(["", None, "a"])
print(repr(out.getvalue()))
print(list(csv.reader(["  a   b  ", out.getvalue()], **opts)))
