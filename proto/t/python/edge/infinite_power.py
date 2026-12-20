# SPDX-License-Identifier: MIT
inf = float("inf")
for x, y in [(0., -inf), (-inf, .5), (-inf, -3), (-inf, 3), (-1., inf)]:
    try: print(x ** y)
    except Exception as e: print(type(e).__name__)
