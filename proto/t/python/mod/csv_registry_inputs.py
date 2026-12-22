# SPDX-License-Identifier: MIT
import csv
before = csv.list_dialects()
for args, opts in [(('bad', None, 1), {}), (('bad',), dict(quotechar='|', escapechar='|'))]:
    try:
        csv.register_dialect(*args, **opts)
    except (TypeError, ValueError) as exc:
        print(type(exc).__name__)
print(csv.list_dialects() == before)
